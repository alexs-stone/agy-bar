import Foundation

enum Parsers {

    // MARK: - Date & Expiry Helpers

    static func daysUntil(_ isoDate: String, now: Date = Date()) -> Int? {
        let trimmed = isoDate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        guard let target = df.date(from: trimmed) else { return nil }
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: now)
        let startTarget = cal.startOfDay(for: target)
        return cal.dateComponents([.day], from: startToday, to: startTarget).day
    }

    static func expiryBadgeText(days: Int?, kind: CreditKind? = nil) -> (text: String, level: String) {
        guard let d = days else { return (kind?.noExpiryBadgeLabel ?? "长期/周期", "none") }
        if d < 0 { return ("已过期 \(-d) 天", "expired") }
        if d <= 14 { return ("剩 \(d) 天", "danger") }
        if d <= 30 { return ("剩 \(d) 天", "warn") }
        return ("剩 \(d) 天", "ok")
    }

    static func formatResetCountdown(_ iso: String, now: Date = Date()) -> String {
        guard !iso.isEmpty, !iso.hasPrefix("1970-01-01") else { return "满额" }
        let fFrac = ISO8601DateFormatter()
        fFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fStd = ISO8601DateFormatter()
        fStd.formatOptions = [.withInternetDateTime]
        guard let date = fFrac.date(from: iso) ?? fStd.date(from: iso) else { return "" }
        let diff = Int(date.timeIntervalSince(now))
        if diff <= 0 { return "即将刷新" }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let mins = (diff % 3600) / 60
        if days > 0 { return "\(days)天\(hours)时后刷新" }
        if hours > 0 { return "\(hours)时\(mins)分后刷新" }
        return "\(mins)分后刷新"
    }

    // MARK: - Duplicate & Shared Billing Helpers

    static func findDuplicateEmailAccount(
        email: String?,
        excludingId: UUID,
        in accounts: [GoogleAccountRecord]
    ) -> GoogleAccountRecord? {
        guard let email = email else { return nil }
        let canon = GoogleEmailNormalizer.canonical(email)
        guard !canon.isEmpty, canon.contains("@") else { return nil }
        return accounts.first { other in
            other.id != excludingId && !other.canonicalEmail.isEmpty && other.canonicalEmail == canon
        }
    }

    static func findSharedBillingAccount(
        billingId: String?,
        excludingId: UUID,
        in accounts: [GoogleAccountRecord]
    ) -> GoogleAccountRecord? {
        guard let bid = billingId?.trimmingCharacters(in: .whitespacesAndNewlines), !bid.isEmpty else { return nil }
        return accounts.first { other in
            other.id != excludingId &&
            other.billingAccountId.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(bid) == .orderedSame
        }
    }

    /// Deduplicates accounts sharing the same GCP Billing Account ID or canonical email
    /// so the menu bar title never double-counts identical USD balances.
    static func computeMenuBarTotalVPSUSD(for accounts: [GoogleAccountRecord], now: Date = Date()) -> Double {
        var seenBillingIds = Set<String>()
        var seenEmails = Set<String>()
        var total = 0.0
        for acc in accounts {
            let bid = acc.billingAccountId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let em = acc.canonicalEmail
            if !bid.isEmpty {
                if seenBillingIds.contains(bid) { continue }
                seenBillingIds.insert(bid)
            }
            if !em.isEmpty {
                if seenEmails.contains(em) { continue }
                seenEmails.insert(em)
            }
            let summary = computeSummary(for: acc, now: now)
            total += CurrencyNormalizer.approximateUSD(summary.usdForVPS, currency: summary.primaryCurrency)
        }
        return total
    }

    // MARK: - Summary & Pro-Rated VPS Runway Calculator

    static func computeSummary(for account: GoogleAccountRecord, now: Date = Date()) -> AccountComputedSummary {
        var usdTotal = 0.0
        var usdVPS = 0.0
        var usdAPI = 0.0
        var colabCU = 0.0
        var flowCR = 0
        var urgentCount = 0
        var seenMonetaryCurrencies = Set<String>()

        struct SimGrant {
            var remaining: Double
            var daysLeft: Int
            var left: Double
        }
        var vpsGrants: [SimGrant] = []

        for c in account.credits {
            let d = daysUntil(c.expiresAt, now: now)
            let isExpired = (d != nil && d! < 0)
            if !isExpired, let d = d, d <= 30, c.remaining > 0 {
                urgentCount += 1
            }
            if isExpired { continue }

            switch c.kind.unit {
            case "USD":
                if c.remaining > 0 {
                    seenMonetaryCurrencies.insert(c.currency)
                    usdTotal += c.remaining
                    if c.kind.coversVPS {
                        usdVPS += c.remaining
                        vpsGrants.append(SimGrant(remaining: c.remaining, daysLeft: d ?? 3650, left: c.remaining))
                    }
                    if c.kind.coversGeminiAPI {
                        usdAPI += c.remaining
                    }
                }
            case "CU":
                colabCU += c.remaining
            case "CR":
                flowCR += Int(c.remaining.rounded())
            default:
                break
            }
        }

        let primaryCurrency = seenMonetaryCurrencies.count == 1 ? (seenMonetaryCurrencies.first ?? "$") : "$"

        let monthlyBurn = account.workloads.reduce(0.0) { $0 + $1.monthlyCostUSD }
        var runway: Double? = nil
        var unusedShortTerm = 0.0

        if monthlyBurn > 0 && !vpsGrants.isEmpty {
            vpsGrants.sort { $0.daysLeft < $1.daysLeft }
            var monthsCovered = 0.0
            for m in 1...120 {
                let monthStartDay = (m - 1) * 30
                var needed = monthlyBurn
                for idx in vpsGrants.indices {
                    if vpsGrants[idx].left <= 0 { continue }
                    let usableDays = max(0, min(30, vpsGrants[idx].daysLeft - monthStartDay))
                    if usableDays <= 0 { continue }
                    let cap = monthlyBurn * (Double(usableDays) / 30.0)
                    let take = min(vpsGrants[idx].left, min(needed, cap))
                    vpsGrants[idx].left -= take
                    needed -= take
                    if needed <= 0.001 { break }
                }
                if needed <= 0.001 {
                    monthsCovered += 1.0
                } else {
                    monthsCovered += (monthlyBurn - needed) / monthlyBurn
                    break
                }
            }
            runway = (monthsCovered * 10).rounded() / 10

            for g in vpsGrants where g.daysLeft > 0 && g.daysLeft <= 100 {
                let maxConsumable = (Double(g.daysLeft) / 30.0) * monthlyBurn
                if g.remaining > maxConsumable {
                    unusedShortTerm += (g.remaining - maxConsumable)
                }
            }
        }

        return AccountComputedSummary(
            primaryCurrency: primaryCurrency,
            usdTotal: (usdTotal * 100).rounded() / 100,
            usdForVPS: (usdVPS * 100).rounded() / 100,
            usdForGeminiAPI: (usdAPI * 100).rounded() / 100,
            colabCU: (colabCU * 100).rounded() / 100,
            flowCredits: flowCR,
            monthlyVPSBurn: (monthlyBurn * 100).rounded() / 100,
            vpsRunwayMonths: runway,
            projectedTrialUnusedUSD: (unusedShortTerm * 100).rounded() / 100,
            urgentExpiringCount: urgentCount
        )
    }

    /// Returns true when an account currently has $0 usable monetary credits
    /// (so Agy Bar can surface the Step 1 `milk-google` / 薅干谷歌 onboarding guide).
    static func shouldRecommendPerksSkill(for account: GoogleAccountRecord, now: Date = Date()) -> Bool {
        let summary = computeSummary(for: account, now: now)
        return summary.usdForVPS <= 0.001 && summary.usdForGeminiAPI <= 0.001
    }

    // MARK: - Antigravity `/usage` JSON Parser

    static func parseAgyUsageJSON(_ rawOutput: String, now: Date = Date()) -> AntigravityQuotaSnapshot {
        guard let startIdx = rawOutput.firstIndex(of: "{"),
              let data = String(rawOutput[startIdx...]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = json["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return AntigravityQuotaSnapshot(fetchedAt: now, buckets: [], errorMessage: "无法解析 agy /usage JSON")
        }

        var buckets: [QuotaBucket] = []
        for grp in groups {
            let gName = grp["name"] as? String ?? "Models"
            guard let rawBuckets = grp["buckets"] as? [[String: Any]] else { continue }
            for b in rawBuckets {
                let id = b["id"] as? String ?? UUID().uuidString
                let name = b["name"] as? String ?? id
                let window = b["window"] as? String ?? ""
                let frac = b["remaining_fraction"] as? Double ?? 0.0
                let reset = b["reset_time"] as? String ?? ""
                let desc = b["description"] as? String ?? ""
                buckets.append(QuotaBucket(
                    id: id,
                    groupName: gName,
                    name: name,
                    window: window,
                    remainingFraction: frac,
                    resetTimeISO: reset,
                    descriptionText: desc
                ))
            }
        }
        return AntigravityQuotaSnapshot(fetchedAt: now, buckets: buckets, errorMessage: nil)
    }

    // MARK: - Colab CLI Output Parser

    static func parseColabOutput(whoami: String, usage: String, now: Date = Date()) -> ColabLiveSnapshot {
        let email = firstCapture(in: whoami, pattern: #"Email:\s+(\S+)"#)
        let balStr = firstCapture(in: usage, pattern: #"Current balance:\s*([0-9.]+)\s*compute units"#)
        let rateStr = firstCapture(in: usage, pattern: #"Usage rate:\s*([0-9.]+)/hr"#)
        let activeStr = firstCapture(in: usage, pattern: #"Active assignments:\s*(\d+)"#)
        return ColabLiveSnapshot(
            fetchedAt: now,
            email: email,
            balanceCU: balStr.flatMap(Double.init),
            usageRatePerHour: rateStr.flatMap(Double.init) ?? 0.0,
            activeAssignments: activeStr.flatMap(Int.init) ?? 0,
            errorMessage: balStr == nil ? "未读取到 Colab 余额" : nil
        )
    }

    // MARK: - GCP Billing Credits Page Text Parser (Structured rows OR raw innerText)

    static func extractCurrencyAmounts(in text: String) -> [(currency: String, value: Double)] {
        let pattern = #"(?i)(US\$|HK\$|NT\$|CA\$|A\$|S\$|\$|€|£|¥|USD|EUR|GBP|HKD|TWD|CAD|AUD|SGD|JPY|CNY)\s*([0-9,]+(?:\.[0-9]{1,2})?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var out: [(String, Double)] = []
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges >= 3 {
            let rawCur = ns.substring(with: m.range(at: 1)).uppercased()
            let rawNum = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ",", with: "")
            guard let val = Double(rawNum) else { continue }
            let norm: String
            switch rawCur {
            case "US$", "USD", "$": norm = "$"
            case "EUR", "€": norm = "€"
            case "GBP", "£": norm = "£"
            case "JPY", "CNY", "¥": norm = "¥"
            case "HKD", "HK$": norm = "HK$"
            case "TWD", "NT$": norm = "NT$"
            case "CAD", "CA$": norm = "CA$"
            case "AUD", "A$": norm = "A$"
            case "SGD", "S$": norm = "S$"
            default: norm = rawCur
            }
            out.append((norm, val))
        }
        return out
    }

    static func parseGCPCreditsText(_ rawText: String) -> [CreditBucket] {
        var normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n")
        let hasStructuredHeader = normalized.contains("---STRUCTURED-ROWS---")
        if hasStructuredHeader {
            normalized = normalized.replacingOccurrences(of: "---STRUCTURED-ROWS---", with: "")
        }

        var blocks: [String] = []
        if hasStructuredHeader || normalized.contains("---ROW---") {
            blocks = normalized
                .components(separatedBy: "---ROW---")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            let lines = normalized
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let anchorPattern = #"(?i)(Welcome credit|Free\s+Trial|Google Developer Program|Gen AI & Cloud|Startup credit|Promotional credit|Google Cloud credit|CREDIT_TYPE_MONTHLY)|欢迎赠金|免费试用|促销赠金|开发者计划|赠金"#
            let creditIdLinePattern = #"(?i)^(FreeTrial|.*:CreditId-|.*:Credit-|[0-9a-f]{8}-[0-9a-f]{4}-)"#

            var current: [String] = []
            for line in lines {
                let isCreditIdMetadata = line.range(of: creditIdLinePattern, options: .regularExpression) != nil
                let isAnchor = !isCreditIdMetadata && (line.range(of: anchorPattern, options: .regularExpression) != nil)
                let currentText = current.joined(separator: "\n")
                let currentHasMoney = !extractCurrencyAmounts(in: currentText).isEmpty
                let currentHasDates = !extractISODates(from: currentText).isEmpty

                if isAnchor && !current.isEmpty && currentHasMoney && currentHasDates {
                    blocks.append(currentText)
                    current = [line]
                } else if isAnchor && current.isEmpty {
                    current = [line]
                } else if !current.isEmpty {
                    current.append(line)
                }
            }
            if !current.isEmpty {
                blocks.append(current.joined(separator: "\n"))
            }
        }

        var results: [CreditBucket] = []
        for (idx, block) in blocks.enumerated() {
            // Skip explicitly expired / canceled historical rows in GCP Billing table (EN + ZH)
            if block.range(of: #"(?i)\b(Expired|Canceled|Cancelled)\b|已过期|已取消"#, options: .regularExpression) != nil {
                continue
            }

            let amounts = extractCurrencyAmounts(in: block)
            guard !amounts.isEmpty else { continue }

            let currency = amounts[0].currency
            let remaining = amounts[0].value
            let total = amounts.count >= 2 ? max(amounts[0].value, amounts[1].value) : remaining
            guard total > 0 else { continue }

            let dates = extractISODates(from: block)
            let expiresAt = dates.last ?? ""

            let isTrial = block.range(of: #"(?i)(welcome credit|free\s*trial|FreeTrial)|欢迎赠金|免费试用"#, options: .regularExpression) != nil
            let kind: CreditKind = isTrial ? .gcpFreeTrial : .gdpMonthlyCredit
            let label = isTrial
                ? (currency == "$" ? "GCP $300 新户试用赠金 (Welcome credit)" : "GCP 试用赠金 (Welcome credit)")
                : "Ultra/Pro 月度 Gen AI & Cloud 赠金"

            results.append(CreditBucket(
                id: "gcp-\(kind.rawValue)-\(expiresAt.isEmpty ? "noexp" : expiresAt)-\(idx)",
                kind: kind,
                label: label,
                remaining: remaining,
                total: total,
                currency: currency,
                expiresAt: expiresAt,
                note: isTrial
                    ? "自动同步自 GCP Billing（2026-11-16 新规起仅限 VPS/基建）"
                    : "自动同步自 GCP Billing（支持 VPS + Gemini API 付费层）"
            ))
        }
        return results
    }

    // MARK: - Developer Benefits & Flow Text Parsers

    static func parseBenefitsPage(_ text: String) -> (actionRequired: Bool, detectedPlan: String?) {
        let actionReq = text.range(
            of: #"(?i)(Action Required|Apply credit|Claim.*\$100|Claim.*\$40|Claim.*\$10)"#,
            options: .regularExpression
        ) != nil

        var plan: String? = nil
        if text.range(of: #"(?i)\$100\s+monthly\s+Gen\s+AI"#, options: .regularExpression) != nil {
            plan = "Google AI Ultra (20x)"
        } else if text.range(of: #"(?i)\$40\s+monthly\s+Gen\s+AI"#, options: .regularExpression) != nil {
            plan = "Google Developer Premium"
        } else if text.range(of: #"(?i)(\$10\s+monthly\s+Gen\s+AI|Google\s+AI\s+Pro)"#, options: .regularExpression) != nil {
            plan = "Google AI Pro (5x)"
        }
        return (actionReq, plan)
    }

    static func parseBenefitsActionRequired(_ text: String) -> Bool {
        parseBenefitsPage(text).actionRequired
    }

    static func parseFlowCreditsFromText(_ text: String, now: Date = Date()) -> (remaining: Double, resetDate: String)? {
        // Matches real Flow DOM: "24,600 Google Flow creditsResets Dec 23 at 11:47 PM"
        // as well as "24,600 AI credits", "24,600 Flow credits", "24600 积分"
        let patterns = [
            #"([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{2,6})\s*(?:Google\s+Flow\s+|Flow\s+|AI\s+)?(?:credits|积分)"#,
            #"(?:Google\s+Flow\s+|Flow\s+|AI\s+)?(?:credits|积分)[^\d]{0,20}([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{2,6})"#
        ]
        for pat in patterns {
            if let numStr = firstCapture(in: text, pattern: pat),
               let val = Double(numStr.replacingOccurrences(of: ",", with: "")),
               val >= 0 && val <= 200_000 {
                let isoDates = extractISODates(from: text)
                if let explicit = isoDates.first {
                    return (val, explicit)
                }
                if let inferred = extractNextMonthDayISO(from: text, now: now) {
                    return (val, inferred)
                }
                return (val, "")
            }
        }
        return nil
    }

    // MARK: - Regex & Date Extraction Helpers

    private static let monthMap: [String: Int] = [
        "jan": 1, "january": 1,
        "feb": 2, "february": 2,
        "mar": 3, "march": 3,
        "apr": 4, "april": 4,
        "may": 5,
        "jun": 6, "june": 6,
        "jul": 7, "july": 7,
        "aug": 8, "august": 8,
        "sep": 9, "sept": 9, "september": 9,
        "oct": 10, "october": 10,
        "nov": 11, "november": 11,
        "dec": 12, "december": 12
    ]

    static func extractISODates(from text: String) -> [String] {
        var dates = Set<String>()

        for iso in allCaptures(in: text, pattern: #"\b(20\d{2}-\d{2}-\d{2})\b"#) {
            dates.insert(iso)
        }

        // Slash dates like 2027/3/1 or 2027/03/01
        if let slashRegex = try? NSRegularExpression(pattern: #"\b(20\d{2})/(\d{1,2})/(\d{1,2})\b"#) {
            let ns = text as NSString
            for m in slashRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges >= 4 {
                let yr = ns.substring(with: m.range(at: 1))
                let mm = Int(ns.substring(with: m.range(at: 2))) ?? 1
                let dd = Int(ns.substring(with: m.range(at: 3))) ?? 1
                dates.insert(String(format: "%@-%02d-%02d", yr, mm, dd))
            }
        }

        // Chinese dates like 2027年3月1日 or 2027年03月01日
        if let zhRegex = try? NSRegularExpression(pattern: #"(20\d{2})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日"#) {
            let ns = text as NSString
            for m in zhRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges >= 4 {
                let yr = ns.substring(with: m.range(at: 1))
                let mm = Int(ns.substring(with: m.range(at: 2))) ?? 1
                let dd = Int(ns.substring(with: m.range(at: 3))) ?? 1
                dates.insert(String(format: "%@-%02d-%02d", yr, mm, dd))
            }
        }

        let engPattern = #"(?i)\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t|tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+(\d{1,2}),?\s+(20\d{2})\b"#
        if let regex = try? NSRegularExpression(pattern: engPattern) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 4 {
                let mon = ns.substring(with: m.range(at: 1)).lowercased()
                let day = Int(ns.substring(with: m.range(at: 2))) ?? 1
                let yr = ns.substring(with: m.range(at: 3))
                if let mm = monthMap[mon] {
                    dates.insert(String(format: "%@-%02d-%02d", yr, mm, day))
                }
            }
        }
        return dates.sorted()
    }

    /// Parses yearless reset strings like "Resets Dec 23 at 11:47 PM" relative to `now`.
    static func extractNextMonthDayISO(from text: String, now: Date = Date()) -> String? {
        let pattern = #"(?i)(?:Resets?|重置[^\w]{0,6})\s*(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t|tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+(\d{1,2})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 3 else { return nil }
        let monKey = ns.substring(with: m.range(at: 1)).lowercased()
        guard let month = monthMap[monKey],
              let day = Int(ns.substring(with: m.range(at: 2))) else { return nil }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let curYear = cal.component(.year, from: now)
        let startToday = cal.startOfDay(for: now)

        for yr in [curYear, curYear + 1] {
            var comps = DateComponents()
            comps.year = yr
            comps.month = month
            comps.day = day
            if let candidate = cal.date(from: comps), candidate >= startToday {
                return String(format: "%04d-%02d-%02d", yr, month, day)
            }
        }
        return nil
    }

    static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    static func allCaptures(in text: String, pattern: String) -> StringArray {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges >= 2 else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }
}

typealias StringArray = [String]
