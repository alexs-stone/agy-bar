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
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let fixedNow = df.date(from: "2026-11-30")!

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

        // 2. Test agy /usage JSON parsing + fractional-second ISO countdown
        let agySample = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.5979,"reset_time":"2026-12-03T07:02:08.456Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.9971,"reset_time":"2026-11-30T16:38:09Z"}]}]}}}
        """
        let agyParsed = Parsers.parseAgyUsageJSON(agySample)
        assertEqual(agyParsed.buckets.count, 2, "Should parse 2 agy buckets")
        assertTrue(abs((agyParsed.geminiWeekly?.remainingFraction ?? 0) - 0.5979) < 0.001, "Weekly fraction mismatch")
        assertTrue(!Parsers.formatResetCountdown("2026-12-03T07:02:08.456Z", now: fixedNow).isEmpty, "Fractional ISO countdown must parse")

        // 3. Test Colab CLI output parsing
        let colabParsed = Parsers.parseColabOutput(
            whoami: "Auth provider: oauth2\nEmail: demo@gmail.com\n",
            usage: "Current balance: 2500.00 compute units\nUsage rate: 0.00/hr\nActive assignments: 0\n"
        )
        assertEqual(colabParsed.email, "demo@gmail.com", "Colab email")
        assertEqual(colabParsed.balanceCU, 2500.0, "Colab balance")
        assertEqual(colabParsed.activeAssignments, 0, "Colab active assignments")

        // 4. Test real verbatim GCP Billing /credits/all DOM rows (including Credit IDs & Expired rows!)
        let gcpVerbatimText = """
        Welcome credit · Available · 100% · $300.00 · $300.00 · One-time
        FreeTrial:Credit-01DEMO-A1B2C3-999999
        Certain usage; see the terms for free trial. · November 30, 2026 · March 1, 2027 · Net pricing
        Google Developer Program premium benefit - CREDIT_TYPE_MONTHLY · Available · 100% · $100.00 · $100.00 · One-time
        3df82b6b-e3b6-448e-be63-5444c0a1feab-CREDIT_TYPE_MONTHLY-afaeea1d-4828-4a53-b879-99e0686e674b
        Following services: all of Google Cloud Platform and Google Maps APIs. · November 30, 2026 · November 27, 2027 · List pricing
        Promotional credit · Expired · 0% · $0.00 · $50.00 · One-time
        January 1, 2025 · June 1, 2025
        """
        let credits = Parsers.parseGCPCreditsText(gcpVerbatimText)
        assertEqual(credits.count, 2, "Should parse 2 active GCP credits and skip Expired")
        assertEqual(credits[0].kind, .gcpFreeTrial, "First should be trial")
        assertEqual(credits[0].expiresAt, "2027-03-01", "Trial expiry must not be chopped by FreeTrial:Credit ID")
        assertEqual(credits[1].kind, .gdpMonthlyCredit, "Second should be monthly credit")
        assertEqual(credits[1].expiresAt, "2027-11-27", "Monthly credit expiry must not be chopped by CREDIT_TYPE_MONTHLY ID")
        assertTrue(credits[0].id != credits[1].id, "Credit IDs must be unique")

        // 5. Test real verbatim Google Flow Account dialog text ("24,600 Google Flow creditsResets Dec 23 at 11:47 PM")
        let flowVerbatim = """
        Alice Demoalice99@gmail.com
        Switch account
        24,600 Google Flow creditsResets Dec 23 at 11:47 PM
        Upgrade
        """
        let flowParsed = Parsers.parseFlowCreditsFromText(flowVerbatim, now: fixedNow)
        assertTrue(flowParsed != nil, "Must parse '24,600 Google Flow credits'")
        assertEqual(flowParsed?.remaining, 24600.0, "Flow remaining credits")
        assertEqual(flowParsed?.resetDate, "2026-12-23", "Flow yearless reset date inferred relative to now")

        // 6. Test Developer Benefits tier + Action Required detection
        let benefitsSample = """
        November '26
        $100 monthly Gen AI & Cloud credits
        Action Required
        Apply
        """
        let benParsed = Parsers.parseBenefitsPage(benefitsSample)
        assertTrue(benParsed.actionRequired, "Benefits should detect Action Required")
        assertEqual(benParsed.detectedPlan, "Google AI Ultra (20x)", "Benefits should detect Ultra $100 tier")

        // 7. Test Pro-rated VPS runway + Duplicate Google Email & Shared Billing Deduplication
        let id1 = UUID()
        let id2 = UUID()
        let acc1 = GoogleAccountRecord(
            id: id1,
            alias: "主力 Ultra 20x",
            email: "alice99@gmail.com",
            plan: "Google AI Ultra (20x)",
            billingAccountId: "01DEMO-A1B2C3-999999",
            projectId: "",
            trialUpgraded: false,
            monthlyBenefitActionRequired: false,
            lastWebSyncAt: "",
            credits: credits,
            workloads: [WorkloadItem(id: "w1", name: "Tokyo", region: "asia-northeast1-b", externalIP: "", monthlyCostUSD: 32.94)]
        )
        let acc2Dup = GoogleAccountRecord(
            id: id2,
            alias: "账号 2",
            email: "A.LICE99+alt@googlemail.com",
            plan: "Google AI / GCP",
            billingAccountId: "01DEMO-A1B2C3-999999",
            projectId: "",
            trialUpgraded: false,
            monthlyBenefitActionRequired: false,
            lastWebSyncAt: "",
            credits: credits,
            workloads: []
        )

        let summary = Parsers.computeSummary(for: acc1, now: fixedNow)
        assertEqual(summary.usdForVPS, 400.0, "VPS USD total")
        assertEqual(summary.usdForGeminiAPI, 100.0, "API USD total")
        assertTrue((summary.vpsRunwayMonths ?? 0) >= 5.9 && (summary.vpsRunwayMonths ?? 0) <= 6.2, "Runway should be ~6.1 months")

        // Duplicate detection must catch canonical Gmail match across dots, +tag, case, and googlemail.com
        let foundDup = Parsers.findDuplicateEmailAccount(email: "A.lice99+test@googlemail.com", excludingId: id2, in: [acc1])
        assertEqual(foundDup?.id, id1, "Must detect duplicate Google account across canonical Gmail variations")
        assertTrue(Parsers.findDuplicateEmailAccount(email: "alice99@gmail.com", excludingId: id1, in: [acc1]) == nil, "Must not self-match own account")

        // Menu bar total USD must deduplicate shared billing ID / duplicate email instead of returning $800
        let dedupTotal = Parsers.computeMenuBarTotalVPSUSD(for: [acc1, acc2Dup], now: fixedNow)
        assertEqual(dedupTotal, 400.0, "Menu bar total USD must deduplicate identical billing account")

        // 9. Regression test: Phase 1 interactive login args MUST have zero debugging/automation flags
        let loginArgs = BrowserLaunchArgs.interactiveLogin(
            profilePath: "/tmp/demo-profile",
            initialURL: "https://console.cloud.google.com/billing"
        )
        assertTrue(loginArgs.contains("--user-data-dir=/tmp/demo-profile"), "Interactive login must use isolated profile")
        let forbiddenPrefixes = [
            "--remote-debugging-port",
            "--remote-debugging-pipe",
            "--remote-allow-origins",
            "--enable-automation",
            "--headless"
        ]
        for flag in forbiddenPrefixes {
            assertTrue(!loginArgs.contains(where: { $0.hasPrefix(flag) }), "Interactive login must NOT include \(flag)")
        }

        let headlessArgs = BrowserLaunchArgs.headlessCDP(
            profilePath: "/tmp/demo-profile",
            initialURL: "about:blank"
        )
        assertTrue(headlessArgs.contains("--headless=new"), "Phase 2 sync must run headless")
        assertTrue(headlessArgs.contains("--remote-debugging-port=0"), "Phase 2 sync must enable ephemeral CDP port")

        // 10. Test concise 3-char prefix + short plan tier formatting
        assertEqual(
            AccountLabelFormatter.defaultShortAlias(email: "alice99@gmail.com", plan: "Google AI Ultra (20x)"),
            "ali Ultra20x",
            "Should format Ultra 20x with 3-char email prefix"
        )
        assertEqual(
            AccountLabelFormatter.defaultShortAlias(email: "bob1234@gmail.com", plan: "Google AI Pro (5x)"),
            "bob Pro 5x",
            "Should format Pro 5x with 3-char email prefix"
        )
        assertEqual(
            AccountLabelFormatter.defaultShortAlias(email: "xy@gmail.com", plan: "Google AI Pro"),
            "xy Pro 5x",
            "Should handle <3 char local parts cleanly"
        )
        assertEqual(
            AccountLabelFormatter.defaultShortAlias(email: "demo@gmail.com", plan: "Google AI / GCP"),
            "dem",
            "Should omit unknown generic plan suffix"
        )

        // 11. Test single structured row parsing (regression for 1-row missing ---ROW--- separator)
        let singleRowText = """
        ---STRUCTURED-ROWS---
        Welcome credit · Available · 82% · $246.50 · $300.00 · November 10, 2026 · February 8, 2027
        """
        let singleParsed = Parsers.parseGCPCreditsText(singleRowText)
        assertEqual(singleParsed.count, 1, "Single structured row must parse cleanly")
        assertEqual(singleParsed[0].kind, .gcpFreeTrial, "Single row should classify as gcpFreeTrial")
        assertEqual(singleParsed[0].remaining, 246.50, "Single row remaining USD")
        assertEqual(singleParsed[0].total, 300.0, "Single row total USD")
        assertEqual(singleParsed[0].expiresAt, "2027-02-08", "Single row expiry ISO date")

        // 12. Test Chinese GCP Console row & US$ + YYYY年M月D日 date parsing
        let chineseRowText = """
        ---STRUCTURED-ROWS---
        欢迎赠金 · 可用 · 80% · US$240.00 · US$300.00 · 2026年11月10日 · 2027年2月8日
        """
        let zhParsed = Parsers.parseGCPCreditsText(chineseRowText)
        assertEqual(zhParsed.count, 1, "Chinese GCP credit row must parse cleanly")
        assertEqual(zhParsed[0].kind, .gcpFreeTrial, "Chinese row should classify as gcpFreeTrial")
        assertEqual(zhParsed[0].remaining, 240.0, "Chinese row remaining USD")
        assertEqual(zhParsed[0].total, 300.0, "Chinese row total USD")
        assertEqual(zhParsed[0].expiresAt, "2027-02-08", "Chinese row expiry ISO date")

        // 13. Regression test: Euro (€) GCP Welcome credit after upgrade + Chinese 已过期 row filtering
        let euroDOMText = """
        ---STRUCTURED-ROWS---
        Welcome credit · 将在 18 天后过期 · 100% · €257.47 · €257.47 · 一次性
        FreeTrialUpgrade:CreditId-FreeTrial:Credit-01DEMO-EU1234-999999
        特定使用情况；请查看免费试用条款。 · 2026年11月30日 · 2026年12月19日 · 净价
        ---ROW---
        Welcome credit · 已过期 · — · €257.47 · €257.47 · 一次性
        FreeTrial:Credit-01DEMO-EU1234-999999
        特定使用情况；请查看免费试用条款。 · 2026年9月19日 · 2026年11月30日 · 净价
        """
        let euroParsed = Parsers.parseGCPCreditsText(euroDOMText)
        assertEqual(euroParsed.count, 1, "Should parse 1 active Euro credit and skip 中文 已过期 row")
        assertEqual(euroParsed[0].kind, .gcpFreeTrial, "Euro Welcome credit must classify as gcpFreeTrial")
        assertEqual(euroParsed[0].currency, "€", "Euro credit currency symbol must be preserved")
        assertEqual(euroParsed[0].remaining, 257.47, "Euro remaining amount")
        assertEqual(euroParsed[0].total, 257.47, "Euro total amount")
        assertEqual(euroParsed[0].expiresAt, "2026-12-19", "Euro expiry date")

        let euroAcc = GoogleAccountRecord(
            id: UUID(),
            alias: "bob Pro 5x",
            email: "bob1234@gmail.com",
            plan: "Google AI Pro (5x)",
            billingAccountId: "01DEMO-EU1234-999999",
            projectId: "",
            trialUpgraded: true,
            monthlyBenefitActionRequired: false,
            lastWebSyncAt: "",
            credits: euroParsed,
            workloads: []
        )
        let euroSummary = Parsers.computeSummary(for: euroAcc, now: fixedNow)
        assertEqual(euroSummary.primaryCurrency, "€", "Account summary primaryCurrency should be €")
        assertEqual(euroSummary.usdForVPS, 257.47, "Account summary VPS amount should stay in native €")

        let combinedUSD = Parsers.computeMenuBarTotalVPSUSD(for: [acc1, euroAcc], now: fixedNow)
        assertTrue(combinedUSD > 690.0 && combinedUSD < 710.0, "Menu bar total should convert €257.47 + $400 into ~$700")

        // 14. Test companion milk-google (薅干谷歌) onboarding recommendation & alexs-stone URLs
        assertEqual(
            Parsers.shouldRecommendPerksSkill(for: acc1, now: fixedNow),
            false,
            "Account with active USD credits should not show unclaimed perks callout"
        )
        assertEqual(
            Parsers.shouldRecommendPerksSkill(for: euroAcc, now: fixedNow),
            false,
            "Account with active Euro credits should not show unclaimed perks callout"
        )
        let unclaimedAcc = GoogleAccountRecord(
            id: UUID(),
            alias: "new Pro 5x",
            email: "newuser@gmail.com",
            plan: "Google AI Pro (5x)",
            billingAccountId: "",
            projectId: "",
            trialUpgraded: false,
            monthlyBenefitActionRequired: false,
            lastWebSyncAt: "12-01 11:00",
            credits: [
                CreditBucket(id: "cu", kind: .colabCU, label: "Colab CU", remaining: 500, total: 500, expiresAt: "", note: ""),
                CreditBucket(id: "flow", kind: .aiCredits, label: "Flow", remaining: 25000, total: 25000, expiresAt: "", note: "")
            ],
            workloads: []
        )
        assertEqual(
            Parsers.shouldRecommendPerksSkill(for: unclaimedAcc, now: fixedNow),
            true,
            "Account with $0 GCP monetary credits should trigger milk-google onboarding even if Colab/Flow exist"
        )
        assertTrue(
            CompanionSkillConfig.skillRepoURL.contains("alexs-stone/milk-google"),
            "Skill repo URL must reference alexs-stone/milk-google"
        )
        assertTrue(
            CompanionSkillConfig.agyBarRepoURL.contains("alexs-stone/agy-bar"),
            "Agy Bar repo URL must reference alexs-stone"
        )
        assertTrue(
            CompanionSkillConfig.installCommand.contains("github.com/alexs-stone/milk-google.git"),
            "Install command must point to alexs-stone/milk-google"
        )

        // 15. Test explicit AI Studio Free Tier quotas & GCP Always Free e2-micro hardware specs
        assertEqual(
            CreditKind.aiStudioFree.freeSpecHeadline,
            "5~30 RPM · 20~14.4K/天 ($0)",
            "AI Studio Free card headline must show concrete RPM and daily RPD range"
        )
        assertTrue(
            CreditKind.aiStudioFree.allowedSummary.contains("5 RPM") &&
            CreditKind.aiStudioFree.allowedSummary.contains("500/天") &&
            CreditKind.aiStudioFree.allowedSummary.contains("14.4K/天"),
            "AI Studio Free allowedSummary must detail Hydrogen/Flash, 3.5 Lite, and Gemma 4 quotas"
        )
        assertEqual(
            Parsers.expiryBadgeText(days: nil, kind: .aiStudioFree).text,
            "每日午夜重置",
            "AI Studio Free right badge should show daily reset cadence"
        )
        assertEqual(
            CreditKind.gcpAlwaysFree.freeSpecHeadline,
            "e2-micro · 2C / 1G / 30G 标准盘",
            "Always Free VPS card headline must explicitly state e2-micro CPU/RAM/Disk model"
        )
        assertTrue(
            CreditKind.gcpAlwaysFree.allowedSummary.contains("e2-micro") &&
            CreditKind.gcpAlwaysFree.allowedSummary.contains("1GB") &&
            CreditKind.gcpAlwaysFree.allowedSummary.contains("pd-standard") &&
            CreditKind.gcpAlwaysFree.allowedSummary.contains("200GB"),
            "Always Free VPS allowedSummary must list exact e2-micro CPU, 1GB RAM, 30GB pd-standard, and Standard 200GB egress"
        )
        assertEqual(
            Parsers.expiryBadgeText(days: nil, kind: .gcpAlwaysFree).text,
            "永久 $0/月",
            "Always Free VPS right badge should show permanent $0/mo"
        )

        print("ALL 15 NATIVE SWIFT TEST SUITES PASSED!")
    }
}
