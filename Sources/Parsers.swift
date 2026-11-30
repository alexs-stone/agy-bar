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

    static func expiryBadgeText(days: Int?) -> (text: String, level: String) {
        guard let d = days else { return ("长期/周期", "none") }
        if d < 0 { return ("已过期 \(-d) 天", "expired") }
        if d <= 14 { return ("剩 \(d) 天", "danger") }
        if d <= 30 { return ("剩 \(d) 天", "warn") }
        return ("剩 \(d) 天", "ok")
    }

    static func formatResetCountdown(_ iso: String, now: Date = Date()) -> String {
        guard !iso.isEmpty, !iso.hasPrefix("1970-01-01") else { return "满额" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        guard let date = f.date(from: iso) else { return "" }
        let diff = Int(date.timeIntervalSince(now))
        if diff <= 0 { return "即将刷新" }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let mins = (diff % 3600) / 60
        if days > 0 { return "\(days)天\(hours)时后刷新" }
        if hours > 0 { return "\(hours)时\(mins)分后刷新" }
        return "\(mins)分后刷新"
    }

    // MARK: - Summary & Pro-Rated VPS Runway Calculator

    static func computeSummary(for account: GoogleAccountRecord, now: Date = Date()) -> AccountComputedSummary {
        var usdTotal = 0.0
        var usdVPS = 0.0
        var usdAPI = 0.0
        var colabCU = 0.0
        var flowCR = 0
        var urgentCount = 0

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

    // MARK: - GCP Billing Credits Page Text Parser (Works on live DOM innerText AND manual paste)

    static func parseGCPCreditsText(_ rawText: String) -> [CreditBucket] {
        let lines = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let anchorPattern = #"(?i)(Welcome credit|Free\s*Trial|Google Developer Program|CREDIT_TYPE_MONTHLY|Gen AI & Cloud|Startup credit|Promotional credit)"#
        var blocks: [String] = []
        var current: [String] = []

        for line in lines {
            let isAnchor = line.range(of: anchorPattern, options: .regularExpression) != nil
            let currentHasMoney = current.contains { $0.range(of: #"\$[0-9]"#, options: .regularExpression) != nil }
            if isAnchor && !current.isEmpty && currentHasMoney {
                blocks.append(current.joined(separator: "\n"))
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

        var results: [CreditBucket] = []
        for (idx, block) in blocks.enumerated() {
            let monies = allCaptures(in: block, pattern: #"\$([0-9,]+(?:\.[0-9]{1,2})?)"#)
                .compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }
            guard !monies.isEmpty else { continue }

            let remaining = monies[0]
            let total = monies.count >= 2 ? max(monies[0], monies[1]) : remaining
            let dates = extractISODates(from: block)
            let expiresAt = dates.last ?? ""

            let isTrial = block.range(of: #"(?i)welcome credit|free\s*trial"#, options: .regularExpression) != nil
            let kind: CreditKind = isTrial ? .gcpFreeTrial : .gdpMonthlyCredit
            let label = isTrial
                ? "GCP $300 新户试用赠金 (Welcome credit)"
                : "Ultra/Pro 月度 Gen AI & Cloud 赠金"

            results.append(CreditBucket(
                id: "gcp-\(kind.rawValue)-\(expiresAt.isEmpty ? String(idx) : expiresAt)",
                kind: kind,
                label: label,
                remaining: remaining,
                total: total,
                expiresAt: expiresAt,
                note: isTrial
                    ? "自动同步自 GCP Billing（2026-11-16 新规起仅限 VPS/基建）"
                    : "自动同步自 GCP Billing（支持 VPS + Gemini API 付费层）"
            ))
        }
        return results
    }

    // MARK: - Developer Benefits & Flow Text Parsers

    static func parseBenefitsActionRequired(_ text: String) -> Bool {
        return text.range(of: #"(?i)Action Required|Apply credit|Claim.*\$100|Claim.*\$40|Claim.*\$10"#, options: .regularExpression) != nil
    }

    static func parseFlowCreditsFromText(_ text: String) -> (remaining: Double, resetDate: String)? {
        // Matches patterns like "24,600 credits" or "24,600\nAI credits" or "24600" near credit label
        let patterns = [
            #"([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{3,6})\s*(?:AI\s*)?(?:credits|积分)"#,
            #"(?:AI\s*)?(?:credits|积分)[^\d]{0,20}([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{3,6})"#
        ]
        for pat in patterns {
            if let numStr = firstCapture(in: text, pattern: pat),
               let val = Double(numStr.replacingOccurrences(of: ",", with: "")),
               val >= 0 && val <= 200_000 {
                let dates = extractISODates(from: text)
                return (val, dates.first ?? "")
            }
        }
        return nil
    }

    // MARK: - Regex & Date Extraction Helpers

    static func extractISODates(from text: String) -> [String] {
        var dates = Set<String>()

        for iso in allCaptures(in: text, pattern: #"\b(20\d{2}-\d{2}-\d{2})\b"#) {
            dates.insert(iso)
        }

        let monthMap: [String: String] = [
            "jan": "01", "january": "01",
            "feb": "02", "february": "02",
            "mar": "03", "march": "03",
            "apr": "04", "april": "04",
            "may": "05",
            "jun": "06", "june": "06",
            "jul": "07", "july": "07",
            "aug": "08", "august": "08",
            "sep": "09", "sept": "09", "september": "09",
            "oct": "10", "october": "10",
            "nov": "11", "november": "11",
            "dec": "12", "december": "12"
        ]

        let engPattern = #"(?i)\b(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t|tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+(\d{1,2}),?\s+(20\d{2})\b"#
        if let regex = try? NSRegularExpression(pattern: engPattern) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 4 {
                let mon = ns.substring(with: m.range(at: 1)).lowercased()
                let day = Int(ns.substring(with: m.range(at: 2))) ?? 1
                let yr = ns.substring(with: m.range(at: 3))
                if let mm = monthMap[mon] {
                    dates.insert(String(format: "%@-%@-%02d", yr, mm, day))
                }
            }
        }
        return dates.sorted()
    }

    static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    static func allCaptures(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges >= 2 else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }
}
