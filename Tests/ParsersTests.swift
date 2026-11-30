import Foundation

@main
struct ParsersTestRunner {
    static func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
        if a != b {
            fputs("FAIL: \(msg) | got=\(a) expected=\(b)\n", stderr)
            exit(1)
        }
    }

    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        // 1. Test 2026-11-16 scope rules & monetary pill scoping
        assertTrue(CreditKind.gcpFreeTrial.coversVPS, "Trial must cover VPS")
        assertTrue(!CreditKind.gcpFreeTrial.coversGeminiAPI, "Trial must NOT cover Gemini API")
        assertTrue(CreditKind.gdpMonthlyCredit.coversVPS, "Monthly credit must cover VPS")
        assertTrue(CreditKind.gdpMonthlyCredit.coversGeminiAPI, "Monthly credit must cover Gemini API")
        assertTrue(CreditKind.gcpFreeTrial.showsMonetaryScopePills, "Trial USD bucket shows VPS/API pills")
        assertTrue(CreditKind.gdpMonthlyCredit.showsMonetaryScopePills, "Monthly USD bucket shows VPS/API pills")
        assertTrue(!CreditKind.colabCU.showsMonetaryScopePills, "Colab CU must not show VPS/API pills")
        assertTrue(!CreditKind.aiCredits.showsMonetaryScopePills, "Flow credits must not show VPS/API pills")
        assertTrue(CreditKind.colabCU.warningSummary == nil, "Colab CU must not carry irrelevant VPS exclusion warning")
        assertTrue(CreditKind.aiCredits.warningSummary == nil, "Flow credits must not carry irrelevant VPS exclusion warning")

        // 2. Test agy /usage JSON parsing
        let agySample = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.5979,"reset_time":"2026-12-03T07:02:08Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.9971,"reset_time":"2026-11-30T16:38:09Z"}]}]}}}
        """
        let agyParsed = Parsers.parseAgyUsageJSON(agySample)
        assertEqual(agyParsed.buckets.count, 2, "Should parse 2 agy buckets")
        assertTrue(abs((agyParsed.geminiWeekly?.remainingFraction ?? 0) - 0.5979) < 0.001, "Weekly fraction mismatch")

        // 3. Test Colab CLI output parsing
        let colabParsed = Parsers.parseColabOutput(
            whoami: "Auth provider: oauth2\nEmail: demo@gmail.com\n",
            usage: "Current balance: 2500.00 compute units\nUsage rate: 0.00/hr\nActive assignments: 0\n"
        )
        assertEqual(colabParsed.email, "demo@gmail.com", "Colab email")
        assertEqual(colabParsed.balanceCU, 2500.0, "Colab balance")
        assertEqual(colabParsed.activeAssignments, 0, "Colab active assignments")

        // 4. Test GCP Billing Credits DOM text parsing
        let gcpText = """
        Welcome credit
        Available
        $300.00 / $300.00 (100%)
        Nov 30, 2026 – March 1, 2027

        Google Developer Program premium benefit - CREDIT_TYPE_MONTHLY
        Available
        $100.00 / $100.00 (100%)
        Nov 30, 2026 – November 27, 2027
        """
        let credits = Parsers.parseGCPCreditsText(gcpText)
        assertEqual(credits.count, 2, "Should parse 2 GCP credits")
        assertEqual(credits[0].kind, .gcpFreeTrial, "First should be trial")
        assertEqual(credits[0].expiresAt, "2027-03-01", "Trial expiry date")
        assertEqual(credits[1].kind, .gdpMonthlyCredit, "Second should be monthly credit")
        assertEqual(credits[1].expiresAt, "2027-11-27", "Monthly credit expiry date")

        // 5. Test Pro-rated VPS runway calculation
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let fixedNow = df.date(from: "2026-11-30")!
        let acc = GoogleAccountRecord(
            id: UUID(),
            alias: "Test",
            email: "test@example.com",
            plan: "Ultra 20x",
            billingAccountId: "",
            projectId: "",
            trialUpgraded: false,
            monthlyBenefitActionRequired: false,
            lastWebSyncAt: "",
            credits: credits,
            workloads: [WorkloadItem(id: "w1", name: "Tokyo", region: "asia-northeast1-b", externalIP: "", monthlyCostUSD: 32.94)]
        )
        let summary = Parsers.computeSummary(for: acc, now: fixedNow)
        assertEqual(summary.usdForVPS, 400.0, "VPS USD total")
        assertEqual(summary.usdForGeminiAPI, 100.0, "API USD total")
        assertTrue((summary.vpsRunwayMonths ?? 0) >= 5.9 && (summary.vpsRunwayMonths ?? 0) <= 6.2, "Runway should be ~6.1 months")

        print("ALL 5 NATIVE SWIFT TESTS PASSED!")
    }
}
