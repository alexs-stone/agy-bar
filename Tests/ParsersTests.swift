import Foundation

@main
struct ParsersTestRunner {
    static func runAuditRegressions() {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let now = df.date(from: "2026-12-02")!
        var failures = 0
        var checks = 0
        func check(_ condition: Bool, _ message: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL audit: \(message)") }
        }
        func near(_ actual: Double?, _ expected: Double, _ message: String) {
            check(actual.map { abs($0 - expected) < 0.001 } ?? false, "\(message): got \(String(describing: actual)), expected \(expected)")
        }
        func credit(_ id: String, _ amount: Double, currency: String = "USD", expires: String = "") -> CreditBucket {
            CreditBucket(id: id, kind: .gcpFreeTrial, label: id, remaining: amount,
                         total: amount, currency: currency, expiresAt: expires, note: "")
        }
        func account(_ credits: [CreditBucket], burn: Double = 100) -> GoogleAccountRecord {
            GoogleAccountRecord(id: UUID(), alias: "Audit", email: "audit@example.invalid", plan: "",
                billingAccountId: "audit", projectId: "", trialUpgraded: false,
                monthlyBenefitActionRequired: false, lastWebSyncAt: "", credits: credits,
                workloads: [WorkloadItem(id: "vm", name: "vm", region: "", externalIP: "", monthlyCostUSD: burn)])
        }

        for value in [0, 9, 10] {
            for suffix in ["", "Resets Dec 23 at 11:47 PM"] {
                near(Parsers.parseFlowCreditsFromText("\(value) Google Flow credits\(suffix)", now: now)?.remaining,
                     Double(value), "Flow \(value) with suffix '\(suffix)'")
            }
        }
        check(Parsers.parseFlowCreditsFromText("Google Flow creditsResets Dec 23 at 11:47 PM", now: now) == nil,
              "Reset day must not become a balance")
        near(Parsers.parseFlowCreditsFromText("AI credits: 9", now: now)?.remaining, 9, "Explicit balance after label")

        let aliases = [("$", "USD"), ("€", "EUR"), ("£", "GBP"), ("HK$", "HKD"),
                       ("NT$", "TWD"), ("CA$", "CAD"), ("A$", "AUD"), ("S$", "SGD"),
                       ("CNY", "CNY"), ("JPY", "JPY"), ("¥", "XXX")]
        for (legacy, iso) in aliases {
            check(Parsers.extractCurrencyAmounts(in: "\(legacy) 100.00").first?.currency == iso, "Parse ISO identity for \(legacy)")
            let fixture: [String: Any] = ["id": "legacy", "kind": "gcp_free_trial", "label": "Legacy",
                "remaining": 100, "total": 100, "currency": legacy, "expiresAt": "", "note": ""]
            let data = try! JSONSerialization.data(withJSONObject: fixture)
            let decoded = try! JSONDecoder().decode(CreditBucket.self, from: data)
            check(decoded.currency == iso, "Migrate legacy \(legacy) to \(iso)")
            let encoded = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as! [String: Any]
            check(encoded["currency"] as? String == iso, "Persist ISO \(iso)")
        }
        for code in ["USD", "EUR", "CNY", "JPY"] {
            check(Parsers.extractCurrencyAmounts(in: "\(code)100.00").first?.currency == code,
                  "ISO currency adjacent to amount remains supported: \(code)")
        }
        check(Parsers.extractCurrencyAmounts(in: "Dec 23 at 11:47 PM").isEmpty, "Date tokens are not money")
        let mixed = account([credit("usd", 100), credit("eur", 100, currency: "EUR")])
        let mixedSummary = Parsers.computeSummary(for: mixed, now: now)
        near(mixedSummary.usdForVPS, 216.5, "Mixed currencies converted per bucket")
        near(mixedSummary.usdTotal, 216.5, "Mixed total is USD")
        near(Parsers.computeMenuBarTotalVPSUSD(for: [mixed], now: now), 216.5, "Menu total converts exactly once")
        let euro = account([credit("eur", 100, currency: "EUR")])
        near(Parsers.computeSummary(for: euro, now: now).vpsRunwayMonths, 1.2, "EUR versus USD burn")
        for unknown in ["¥", "XXX", "ZZZ", "CHF"] {
            let summary = Parsers.computeSummary(for: account([credit("unknown", 100, currency: unknown)]), now: now)
            near(summary.usdForVPS, 0, "Unknown FX \(unknown) excluded from USD coverage")
            check(summary.vpsRunwayMonths == nil || summary.vpsRunwayMonths == 0, "Unknown FX cannot fund runway")
        }

        let overlap = Parsers.computeSummary(for: account([
            credit("a", 50, expires: "2026-12-17"), credit("b", 50, expires: "2026-12-17")
        ]), now: now)
        near(overlap.vpsRunwayMonths, 0.5, "Overlapping expiry uses one spending timeline")
        near(overlap.projectedTrialUnusedUSD, 50, "Overlapping leftover is counted")
        let staggeredCredits = [credit("late", 100, expires: "2027-01-01"), credit("early", 100, expires: "2026-12-17")]
        let staggered = Parsers.computeSummary(for: account(staggeredCredits), now: now)
        near(staggered.vpsRunwayMonths, 1, "Staggered expiry runway")
        near(staggered.projectedTrialUnusedUSD, 100, "Staggered expiry leftover")
        check(staggered == Parsers.computeSummary(for: account(staggeredCredits.reversed()), now: now), "Grant input order must not matter")
        let continuing = Parsers.computeSummary(for: account([
            credit("early", 100, expires: "2026-12-17"), credit("ongoing", 100)
        ]), now: now)
        near(continuing.vpsRunwayMonths, 1.5, "Nonexpiring grant continues after expiry")
        near(continuing.projectedTrialUnusedUSD, 50, "Early leftover despite later coverage")
        let partial = Parsers.computeSummary(for: account([
            credit("early", 20, expires: "2026-12-05"), credit("later", 80, expires: "2026-12-11")
        ]), now: now)
        near(partial.vpsRunwayMonths, 0.3, "Staggered partial-month windows cannot overlap")
        near(partial.projectedTrialUnusedUSD, 70, "Partial-month leftovers share one burn budget")
        let mixedExpiry = Parsers.computeSummary(for: account([
            credit("eur", 100, currency: "EUR", expires: "2026-12-17"),
            credit("unknown", 100, currency: "¥", expires: "2026-12-17")
        ]), now: now)
        near(mixedExpiry.vpsRunwayMonths, 0.5, "Converted expiry runway excludes unknown FX")
        near(mixedExpiry.projectedTrialUnusedUSD, 66.5, "Unused credit is converted USD, not native currency")
        let boundary = Parsers.computeSummary(for: account([
            credit("today", 50, expires: "2026-12-02"), credit("yesterday", 50, expires: "2026-12-01")
        ]), now: now)
        near(boundary.vpsRunwayMonths, 0, "Expiry day has no assumed spending window")
        near(boundary.projectedTrialUnusedUSD, 50, "Expiry-day unspent amount")
        check(Parsers.computeSummary(for: account([credit("a", 100)], burn: 0), now: now).vpsRunwayMonths == nil,
              "No burn does not imply a finite runway")

        for name in ["Promotional credit", "Startup credit", "Google Cloud credit", "Google Developer Program bonus"] {
            let rows = Parsers.parseGCPCreditsText("---STRUCTURED-ROWS---\n\(name)\n$50.00\n$100.00\n2026-12-01\n2027-01-01")
            check(rows.first?.kind.rawValue == "gcp_other_credit", "Generic \(name) is not monthly")
            check(rows.first?.label == name, "Preserve original \(name) label")
            check(rows.first?.kind.coversVPS == false && rows.first?.kind.coversGeminiAPI == false, "Unknown scope is not confirmed coverage")
            near(Parsers.computeSummary(for: account(rows), now: now).usdForVPS, 0, "Generic credit excluded from VPS runway")
            near(Parsers.computeSummary(for: account(rows), now: now).usdTotal, 50, "Generic credit remains in monetary total")
            check(!rows[0].kind.showsMonetaryScopePills, "Unknown scope must not show confirmed coverage pills")
            check(!rows[0].kind.validitySummary(.en).contains("12 months"), "Generic credit has no invented lifetime")
        }
        for name in ["Google Developer Program premium benefit - CREDIT_TYPE_MONTHLY", "Monthly Gen AI & Cloud credits"] {
            let rows = Parsers.parseGCPCreditsText("---STRUCTURED-ROWS---\n\(name)\n$50.00\n$100.00")
            check(rows.first?.kind == .gdpMonthlyCredit, "Explicit monthly identifier recognized")
        }
        let inlinePromo = Parsers.parseGCPCreditsText("---STRUCTURED-ROWS---\nStartup credit - My Grant · Available · $50.00 · $100.00")
        check(inlinePromo.first?.label == "Startup credit - My Grant", "Preserve name from inline row")
        check(mixedSummary.usesEstimatedFX, "Static FX is labeled estimated")
        let unknownSummary = Parsers.computeSummary(for: account([credit("unknown", 100, currency: "¥")]), now: now)
        check(unknownSummary.unconvertedCurrencies == ["XXX"], "Unknown currency remains visible as excluded")
        check(CurrencyNormalizer.approximateUSD(100, currency: "¥") == nil, "Ambiguous yen has no guessed FX")
        near(CurrencyNormalizer.approximateUSD(100, currency: "CNY"), 14, "CNY has its own estimated rate")
        near(CurrencyNormalizer.approximateUSD(100, currency: "JPY"), 0.67, "JPY has its own estimated rate")
        check(credit("eur", 100, currency: "EUR").currencySymbol == "€", "Display symbol is separate from stored ISO")
        check(mixedSummary.currencySymbol == "$", "USD summary has clean display symbol")
        var mutable = credit("mutable", 100)
        mutable.currency = "€"
        check(mutable.currency == "EUR", "Currency mutation remains canonical")
        var legacyJSON = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(mutable)) as! [String: Any]
        legacyJSON.removeValue(forKey: "currency")
        let missingCurrency = try! JSONDecoder().decode(CreditBucket.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        check(missingCurrency.currency == "XXX", "Missing currency is unknown, not assumed USD")

        var selected = account([CreditBucket(id: "cu", kind: .colabCU, label: "Colab", remaining: 120, total: 200, expiresAt: "", note: "")])
        selected.email = "a.udit+selected@googlemail.com"
        let live = ColabLiveSnapshot(fetchedAt: now, email: "AUDIT@gmail.com", balanceCU: 42, usageRatePerHour: 0, activeAssignments: 0, errorMessage: nil)
        near(Parsers.accountColabBalance(account: selected, live: live, now: now), 42, "Matching canonical email may use live CU")
        var otherLive = live
        otherLive.email = "other@gmail.com"
        near(Parsers.accountColabBalance(account: selected, live: otherLive, now: now), 120, "Other account live CU never leaks")
        otherLive.email = nil
        near(Parsers.accountColabBalance(account: selected, live: otherLive, now: now), 120, "Missing live identity uses own CU")
        otherLive = live
        otherLive.balanceCU = 0
        near(Parsers.accountColabBalance(account: selected, live: otherLive, now: now), 0, "Matching zero live balance is valid")
        otherLive.errorMessage = "unavailable"
        near(Parsers.accountColabBalance(account: selected, live: otherLive, now: now), 120, "Failed live source uses own CU")
        near(Parsers.accountColabBalance(account: selected, live: nil, now: now), 120, "No live source uses own CU")
        selected.credits[0].expiresAt = "2026-12-01"
        near(Parsers.accountColabBalance(account: selected, live: nil, now: now), 0, "Own CU fallback excludes expired buckets")
        selected.email = ""
        otherLive.email = ""
        otherLive.errorMessage = nil
        otherLive.balanceCU = 500
        near(Parsers.accountColabBalance(account: selected, live: otherLive, now: now), 0, "Empty identities never match")

        let legacyAccount = try! JSONEncoder().encode(selected)
        check((try! JSONDecoder().decode(GoogleAccountRecord.self, from: legacyAccount)).syncIssues == nil,
              "Account without syncIssues decodes compatibly")
        selected.syncIssues = ["GCP: stale"]
        let persisted = try! JSONDecoder().decode(GoogleAccountRecord.self, from: JSONEncoder().encode(selected))
        check(persisted.syncIssues == selected.syncIssues, "Source issues survive account persistence")
        print("AUDIT REGRESSIONS: \(checks - failures)/\(checks) passed")
        if failures > 0 { exit(1) }
    }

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
        runAuditRegressions()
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
        assertEqual(euroParsed[0].currency, "EUR", "Euro credit must store its ISO currency code")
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
        assertEqual(euroSummary.primaryCurrency, "USD", "Account summary monetary fields are USD")
        assertEqual(euroSummary.usdForVPS, 299.95, "Euro balance is converted before aggregation")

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

        // 16. Test Antigravity Quota Reset Detection (zero false alarms on startup / burn, accurate reset trigger)
        let t0 = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!
        let t1 = ISO8601DateFormatter().date(from: "2026-12-01T11:06:00Z")!
        let snapBefore = AntigravityQuotaSnapshot(
            fetchedAt: t0,
            buckets: [
                QuotaBucket(id: "gemini-5h", groupName: "Gemini", name: "5h", window: "5h", remainingFraction: 0.78, resetTimeISO: "2026-12-01T11:04:33Z", descriptionText: ""),
                QuotaBucket(id: "gemini-weekly", groupName: "Gemini", name: "weekly", window: "weekly", remainingFraction: 0.986, resetTimeISO: "2026-12-08T06:04:33Z", descriptionText: ""),
                QuotaBucket(id: "3p-5h", groupName: "3P", name: "5h", window: "5h", remainingFraction: 0.80, resetTimeISO: "2026-12-01T13:01:03Z", descriptionText: "")
            ],
            errorMessage: nil
        )
        assertEqual(
            Parsers.detectQuotaResets(previous: nil, current: snapBefore),
            [],
            "Initial app launch must NEVER trigger a false reset chime"
        )
        let snapConsumedMore = AntigravityQuotaSnapshot(
            fetchedAt: t1,
            buckets: [
                QuotaBucket(id: "gemini-5h", groupName: "Gemini", name: "5h", window: "5h", remainingFraction: 0.65, resetTimeISO: "2026-12-01T11:04:33Z", descriptionText: ""),
                QuotaBucket(id: "gemini-weekly", groupName: "Gemini", name: "weekly", window: "weekly", remainingFraction: 0.980, resetTimeISO: "2026-12-08T06:04:33Z", descriptionText: ""),
                QuotaBucket(id: "3p-5h", groupName: "3P", name: "5h", window: "5h", remainingFraction: 0.72, resetTimeISO: "2026-12-01T13:01:03Z", descriptionText: "")
            ],
            errorMessage: nil
        )
        assertEqual(
            Parsers.detectQuotaResets(previous: snapBefore, current: snapConsumedMore),
            [],
            "Downward quota consumption must not trigger reset chime"
        )
        let snapRefreshed = AntigravityQuotaSnapshot(
            fetchedAt: t1,
            buckets: [
                QuotaBucket(id: "gemini-5h", groupName: "Gemini", name: "5h", window: "5h", remainingFraction: 1.0, resetTimeISO: "2026-12-01T16:04:33Z", descriptionText: ""),
                QuotaBucket(id: "gemini-weekly", groupName: "Gemini", name: "weekly", window: "weekly", remainingFraction: 0.986, resetTimeISO: "2026-12-08T06:04:33Z", descriptionText: ""),
                QuotaBucket(id: "3p-5h", groupName: "3P", name: "5h", window: "5h", remainingFraction: 0.95, resetTimeISO: "2026-12-01T18:01:03Z", descriptionText: "")
            ],
            errorMessage: nil
        )
        assertEqual(
            Parsers.detectQuotaResets(previous: snapBefore, current: snapRefreshed),
            ["Gemini 5小时配额", "Claude / GPT 5小时配额"],
            "Should detect both full 100% reset and substantial (+15%) replenishment while ignoring already-near-full weekly bucket"
        )

        // 17. Test macOS System Glass Reset Sound Engine
        @MainActor func checkGlassSound() {
            assertTrue(QuotaSoundPlayer.canLoadSystemGlass(), "macOS System Glass sound (/System/Library/Sounds/Glass.aiff) must be loadable")
        }
        MainActor.assumeIsolated { checkGlassSound() }

        // 18. Test backward-compatible WorkloadItem JSON decoding, hardware spec inference & region labels
        let legacyWorkloadJSON = """
        {"id":"wl-demo","name":"demo-tokyo-vps (e2-medium 2C4G)","region":"asia-northeast1-b","externalIP":"203.0.113.10","monthlyCostUSD":32.94}
        """
        let decodedWL = try! JSONDecoder().decode(WorkloadItem.self, from: Data(legacyWorkloadJSON.utf8))
        assertEqual(decodedWL.cleanDisplayName, "demo-tokyo-vps", "Should strip parenthetical spec suffix for clean card header")
        assertEqual(decodedWL.resolvedSpecHeadline, "e2-medium · 2C / 4G / 30G 标准盘", "Should infer e2-medium 2C/4G/30G spec from legacy name")
        assertEqual(decodedWL.resolvedSpecHeadline(.en), "e2-medium · 2C / 4G / 30G HDD", "English workload spec localization")
        assertEqual(decodedWL.resolvedRegionLabel, "东京 asia-northeast1-b", "Should map asia-northeast1-b to 东京")
        assertEqual(decodedWL.resolvedRegionLabel(.en), "Tokyo asia-northeast1-b", "Should map asia-northeast1-b to Tokyo in English")
        assertEqual(decodedWL.resolvedSSHCommand, "ssh 203.0.113.10", "Should fall back to ssh <IP> when sshCommand is empty")
        assertEqual(decodedWL.isAlwaysFree, false, "Paid/credit-covered VPS must not be marked isAlwaysFree")

        let freeWL = WorkloadItem(
            id: "wl-free",
            name: "demo-us-free (e2-micro Always Free)",
            region: "us-west1-b",
            externalIP: "203.0.113.20",
            monthlyCostUSD: 0,
            machineSpec: "",
            sshCommand: "ssh demo-us-free",
            note: "Ubuntu 24.04 · 2GB Swap"
        )
        assertEqual(freeWL.cleanDisplayName, "demo-us-free", "Should strip parenthetical suffix on free VPS")
        assertEqual(freeWL.resolvedSpecHeadline, "e2-micro · 2C / 1G / 30G 标准盘", "Should infer e2-micro spec")
        assertEqual(freeWL.resolvedRegionLabel, "美西俄勒冈 us-west1-b", "Should map us-west1-b to 美西俄勒冈")
        assertEqual(freeWL.resolvedRegionLabel(.en), "US Oregon us-west1-b", "Should map us-west1-b to US Oregon in English")
        assertEqual(freeWL.resolvedSSHCommand, "ssh demo-us-free", "Should prefer explicit ssh alias command")
        assertEqual(freeWL.isAlwaysFree, true, "$0 workload must be marked isAlwaysFree")

        // 19. Test 3-Skin System + Appearance Mode (Auto/Light/Dark) + Bilingual ZH/EN Labels
        assertEqual(AppSkin.allCases, [.rings, .editorial, .cockpit], "All 3 native SwiftUI skins must be registered")
        assertEqual(AppSkin.rings.label(.zh), "健康环", "Concise ZH label for Rings")
        assertEqual(AppSkin.rings.label(.en), "Rings", "Concise EN label for Rings")
        assertEqual(AppSkin.editorial.label(.zh), "瑞士极简", "Concise ZH label for Editorial")
        assertEqual(AppSkin.editorial.label(.en), "Minimal", "Concise EN label for Editorial")
        assertEqual(AppSkin.cockpit.label(.zh), "晶透座舱", "Concise ZH label for Cockpit")
        assertEqual(AppSkin.cockpit.label(.en), "Cockpit", "Concise EN label for Cockpit")
        assertEqual(AppAppearanceMode.light.title(.zh), "浅色", "ZH Light label")
        assertEqual(AppAppearanceMode.dark.title(.en), "Dark", "EN Dark label")
        assertEqual(AppLanguage.zh.toggled, .en, "Language toggle zh -> en")
        assertEqual(AppLanguage.en.toggled, .zh, "Language toggle en -> zh")

        // 20. Test Global Extra Reset Radar & Community Prayer Parser (antigravityreset.com)
        let sampleStateJSON = """
        {
          "events": [
            {"id":"2127648858826223888","announcedAt":"2026-12-01T06:19:52.000Z","sourceUrl":"https://x.com/_mohansolo/status/2127648858826223888","text":"Resetting Gemini quota on AGY for all users 🚀\\n\\nKeep swarming with Neon 🐝","product":"Antigravity","author":"_mohansolo","models":["Gemini"],"verified":true},
            {"id":"2125851902009311306","announcedAt":"2026-11-26T07:19:24.000Z","sourceUrl":"https://x.com/_mohansolo/status/2125851902009311306","text":"Resetting Gemini quota for Thanksgiving!","product":"Antigravity","author":"_mohansolo","models":["Gemini"],"verified":true},
            {"id":"2124960419429458207","announcedAt":"2026-11-23T20:16:58.000Z","sourceUrl":"https://x.com/_mohansolo/status/2124960419429458207","text":"Upgrading models across tiers!","product":"Antigravity","author":"_mohansolo","models":["Gemini"],"verified":true},
            {"id":"2124070033534161407","announcedAt":"2026-11-21T09:18:53.000Z","sourceUrl":"https://x.com/_mohansolo/status/2124070033534161407","text":"Caching +22%","product":"Antigravity","author":"_mohansolo","models":["Gemini"],"verified":true},
            {"id":"2122836883877347836","announcedAt":"2026-11-17T23:38:48.000Z","sourceUrl":"https://x.com/_mohansolo/status/2122836883877347836","text":"Turning 1, all models!","product":"Antigravity","author":"_mohansolo","models":[],"verified":true},
            {"id":"2121380918355234957","announcedAt":"2026-11-13T23:13:18.000Z","sourceUrl":"https://x.com/_mohansolo/status/2121380918355234957","text":"Relentless shipping","product":"Antigravity","author":"_mohansolo","models":["Gemini"],"verified":true},
            {"id":"2118855362518675720","announcedAt":"2026-11-06T23:57:39.000Z","sourceUrl":"https://x.com/_mohansolo/status/2118855362518675720","text":"Gemini and Argon","product":"Antigravity","author":"_mohansolo","models":["Gemini","Argon"],"verified":true},
            {"id":"2111220356178751860","announcedAt":"2026-10-16T22:18:52.000Z","sourceUrl":"https://x.com/_mohansolo/status/2111220356178751860","text":"Keep building!","product":"Antigravity","author":"_mohansolo","models":["Gemini","Argon"],"verified":true}
          ],
          "monitor": {"state":"stale","intervalSeconds":240}
        }
        """
        let samplePrayersJSON = """
        {"eventId":"2127648858826223888","count":2035,"countries":[{"country":"US","count":494},{"country":"IT","count":250},{"country":"ID","count":232},{"country":"JP","count":157},{"country":"TW","count":142},{"country":"SG","count":60}],"dailyUsed":1,"resetsAt":"2026-12-02T00:00:00.000Z"}
        """
        let checkTime = ISO8601DateFormatter().date(from: "2026-12-01T15:50:00Z")!
        let globalSnap = GlobalResetParser.parseSnapshot(
            stateData: Data(sampleStateJSON.utf8),
            prayersData: Data(samplePrayersJSON.utf8),
            now: checkTime
        )
        assertTrue(globalSnap != nil, "Must parse antigravityreset.com state + prayers JSON")
        assertEqual(globalSnap?.recordedCount, 8, "Should parse all 8 verified reset events")
        assertEqual(globalSnap?.lastIntervalDays, 5.0, "Last interval between Nov 26 and Dec 1 should be 5.0d")
        assertEqual(globalSnap?.avgIntervalDays, 6.5, "Mean interval across 8 recorded resets should be 6.5d")
        assertEqual(globalSnap?.prayerCount, 2035, "Global prayer count should parse 2035")
        assertEqual(globalSnap?.totalRegions, 6, "Total regions in sample should be 6")
        assertEqual(globalSnap?.topCountries.count, 5, "Top countries should cap at 5")
        assertEqual(globalSnap?.topCountries.first?.flagEmoji, "🇺🇸", "US should render 🇺🇸 flag")
        assertEqual(GlobalResetParser.flagEmoji(forCountryCode: "JP"), "🇯🇵", "JP should render 🇯🇵 flag")
        assertEqual(GlobalResetParser.flagEmoji(forCountryCode: "invalid"), "", "Invalid country code should return empty string")
        assertEqual(globalSnap?.elapsedShortText(now: checkTime, lang: .zh), "9h前", "Elapsed ~9.5h should format as 9h前 in ZH")
        assertEqual(globalSnap?.elapsedShortText(now: checkTime, lang: .en), "9h ago", "Elapsed ~9.5h should format as 9h ago in EN")
        assertEqual(globalSnap?.isResetWindowHot(now: checkTime), false, "9.5h elapsed vs 6.5d avg must not be marked hot")
        let sixDaysLater = checkTime.addingTimeInterval(5.5 * 86400)
        assertEqual(globalSnap?.isResetWindowHot(now: sixDaysLater), true, "~5.9d elapsed vs 6.5d avg should mark reset window hot")
        assertEqual(globalSnap?.events[4].modelsBadge(.zh), "全模型", "Empty models array should display 全模型")
        assertEqual(globalSnap?.events[4].modelsBadge(.en), "All Models", "Empty models array should display All Models in EN")

        // First-launch safety: nil previousSeenEventId must NEVER false-trigger celebration
        assertTrue(
            GlobalResetParser.detectNewGlobalReset(previousSeenEventId: nil, current: globalSnap!) == nil,
            "Initial install must not false-trigger global reset celebration"
        )
        assertTrue(
            GlobalResetParser.detectNewGlobalReset(previousSeenEventId: "2127648858826223888", current: globalSnap!) == nil,
            "Unchanged eventId must not re-trigger celebration"
        )
        let detectedNew = GlobalResetParser.detectNewGlobalReset(
            previousSeenEventId: "2125851902009311306",
            previousSeenDate: ISO8601DateFormatter().date(from: "2026-11-26T07:19:24Z"),
            current: globalSnap!
        )
        assertEqual(detectedNew?.id, "2127648858826223888", "Newer eventId must trigger global reset celebration")
        assertEqual(
            GlobalResetService.originHeaderValue,
            "https://antigravityreset.com",
            "RFC 6454 Origin header must NOT contain a trailing slash"
        )
        assertTrue(!GlobalResetService.originHeaderValue.hasSuffix("/"), "Origin header must never end with /")

        print("ALL 20 NATIVE SWIFT TEST SUITES PASSED!")
    }
}
