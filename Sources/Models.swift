import Foundation
import SwiftUI

// MARK: - Companion Prelude Skill & Ecosystem Links

enum CompanionSkillConfig {
    static let githubOwner = "alexs-stone"
    static let agyBarRepoURL = "https://github.com/alexs-stone/agy-bar"
    static let skillRepoURL = "https://github.com/alexs-stone/milk-google"
    static let installCommand = "git clone https://github.com/alexs-stone/milk-google.git /tmp/milk-google && /tmp/milk-google/install.sh && rm -rf /tmp/milk-google"
    static let agentStarterPrompt = "请使用 milk-google（薅干谷歌）技能，一步步检查并指导我领取 GCP $300 试用赠金、每月 $100/$40/$10 开发者赠金、Colab 算力与 Flow 积分，并配置 $50/月折前预算告警与免密 SSH VPS。"
}

// MARK: - Credit Kind & 2026 Eligibility Scope Rules

enum CreditKind: String, Codable, CaseIterable, Identifiable {
    case gcpFreeTrial = "gcp_free_trial"
    case gdpMonthlyCredit = "gdp_monthly_credit"
    case colabCU = "colab_cu"
    case aiCredits = "ai_credits"
    case aiStudioFree = "aistudio_free"
    case gcpAlwaysFree = "gcp_always_free"

    var id: String { rawValue }

    var unit: String {
        switch self {
        case .gcpFreeTrial, .gdpMonthlyCredit: return "USD"
        case .colabCU: return "CU"
        case .aiCredits: return "CR"
        case .aiStudioFree, .gcpAlwaysFree: return "FREE"
        }
    }

    var badgeTitle: String {
        switch self {
        case .gcpFreeTrial: return "GCP 试用"
        case .gdpMonthlyCredit: return "Ultra/Pro 月赠金"
        case .colabCU: return "Colab 算力"
        case .aiCredits: return "Flow 积分"
        case .aiStudioFree: return "免费 API 层"
        case .gcpAlwaysFree: return "永久免费机"
        }
    }

    var displayName: String {
        switch self {
        case .gcpFreeTrial: return "GCP $300 新户试用赠金"
        case .gdpMonthlyCredit: return "Ultra/Pro 月度 Gen AI & Cloud 赠金"
        case .colabCU: return "Google Colab 计算单元 (CU)"
        case .aiCredits: return "Google One / Flow 月度 AI 积分"
        case .aiStudioFree: return "AI Studio 免费层 API Key"
        case .gcpAlwaysFree: return "GCP Always Free 永久免费机 (e2-micro)"
        }
    }

    /// Headline specification shown in place of generic "$0" text for non-monetary free tiers.
    var freeSpecHeadline: String? {
        switch self {
        case .aiStudioFree:
            return "5~30 RPM · 20~14.4K/天 ($0)"
        case .gcpAlwaysFree:
            return "e2-micro · 2C / 1G / 30G 标准盘"
        case .gcpFreeTrial, .gdpMonthlyCredit, .colabCU, .aiCredits:
            return nil
        }
    }

    /// Right-hand cadence badge when `expiresAt` is empty.
    var noExpiryBadgeLabel: String {
        switch self {
        case .aiStudioFree: return "每日午夜重置"
        case .gcpAlwaysFree: return "永久 $0/月"
        case .aiCredits: return "按月重置"
        case .colabCU: return "90天滚动"
        case .gcpFreeTrial, .gdpMonthlyCredit: return "长期/周期"
        }
    }

    var coversVPS: Bool {
        switch self {
        case .gcpFreeTrial, .gdpMonthlyCredit, .gcpAlwaysFree: return true
        case .colabCU, .aiCredits, .aiStudioFree: return false
        }
    }

    var coversGeminiAPI: Bool {
        switch self {
        case .gdpMonthlyCredit, .aiStudioFree: return true
        case .gcpFreeTrial, .colabCU, .aiCredits, .gcpAlwaysFree: return false
        }
    }

    var showsMonetaryScopePills: Bool {
        unit == "USD"
    }

    var resourceRoleTag: String {
        switch self {
        case .gcpFreeTrial: return "云基建赠金"
        case .gdpMonthlyCredit: return "全能赠金"
        case .colabCU: return "GPU / TPU 算力"
        case .aiCredits: return "Veo / Imagen 积分"
        case .aiStudioFree: return "免费 API ✅"
        case .gcpAlwaysFree: return "永久免费机 ✅"
        }
    }

    var validitySummary: String {
        switch self {
        case .gcpFreeTrial: return "90 天有效，过期清零，VPS 等基建优先抵扣"
        case .gdpMonthlyCredit: return "每笔 12 个月有效，每月可叠加，优先扣最早到期"
        case .colabCU: return "90 天有效可叠加（T4 ~1.15 / L4 ~1.94 CU/h）"
        case .aiCredits: return "按月重置不结转（Ultra 20x 含 25,000/月）"
        case .aiStudioFree: return "长期免费（按独立无结算项目限速，太平洋时间每日午夜重置，0 扣费）"
        case .gcpAlwaysFree: return "升级正式账号（FreeTrialUpgrade）后永久 $0/月，赠金过期后仍免费"
        }
    }

    var allowedSummary: String {
        switch self {
        case .gcpFreeTrial: return "Compute Engine VPS、30GB 标准盘、Standard 200GB 流量、Cloud Run"
        case .gdpMonthlyCredit: return "全部 GCP 云服务（含 VPS）+ Gemini API 付费层（Neon/Carbon）+ Vertex AI"
        case .colabCU: return "云端 GPU（T4 ~1.15 / L4 ~1.94 / A100 ~12 CU/h）与 TPU、ComfyUI/Blender 渲染"
        case .aiCredits: return "Google Flow（Veo 视频 / Imagen 生图）、Whisk"
        case .aiStudioFree: return "Hydrogen / 3.8 Flash: 5 RPM · 250K TPM · 20/天 ｜ 3.5 Lite: 15 RPM · 500/天 ｜ Gemma 4: 30 RPM · 14.4K/天 ｜ Embedding: 1,000/天"
        case .gcpAlwaysFree: return "型号 e2-micro（Xeon 2共享vCPU/0.25基线核 + 1GB内存 + 30GB pd-standard标准机械盘 + Standard 200GB/月出站，推荐配 2GB Swap）· 美区 us-west1/central1/east1 三选一"
        }
    }

    /// Hard exclusions or billing traps worth highlighting in red/orange.
    /// Kept nil for dedicated non-USD buckets (Colab / Flow / Free API) so UI stays uncluttered.
    var warningSummary: String? {
        switch self {
        case .gcpFreeTrial: return "不可用于 Gemini API / Vertex AI（2026-11-16 新规排除）；未升级不可开 GPU"
        case .gcpAlwaysFree: return "仅限美区三区 + pd-standard 标准机械盘；选东京/台湾、Balanced/SSD 盘或关机闲置保留静态 IP 会收费"
        case .gdpMonthlyCredit, .colabCU, .aiCredits, .aiStudioFree: return nil
        }
    }

    /// Calm, actionable tip shown in secondary color.
    var tipSummary: String? {
        switch self {
        case .gcpFreeTrial, .gcpAlwaysFree: return nil
        case .gdpMonthlyCredit: return "每笔 12 个月有效可叠加 · 每月在 Developer Benefits 确认 Apply 入账"
        case .colabCU: return "90 天有效可叠加 · 跑完记得 colab stop 停机防空烧"
        case .aiCredits: return "按月重置不结转 · Antigravity 建议把 AI Credit Overages 设为 Never"
        case .aiStudioFree: return "Neon / Carbon / 3.1 Pro 免费层为 0 需切至月赠金项目；免费层输入默认可能用于改进产品"
        }
    }

    var tintColor: Color {
        switch self {
        case .gcpFreeTrial: return Color(red: 0.15, green: 0.39, blue: 0.92)
        case .gdpMonthlyCredit: return Color(red: 0.02, green: 0.59, blue: 0.41)
        case .colabCU: return Color(red: 0.85, green: 0.47, blue: 0.02)
        case .aiCredits: return Color(red: 0.49, green: 0.23, blue: 0.93)
        case .aiStudioFree: return Color(red: 0.03, green: 0.57, blue: 0.70)
        case .gcpAlwaysFree: return Color(red: 0.35, green: 0.40, blue: 0.48)
        }
    }
}

// MARK: - Core Data Models

struct CreditBucket: Codable, Identifiable, Equatable {
    var id: String
    var kind: CreditKind
    var label: String
    var remaining: Double
    var total: Double
    var currency: String
    var expiresAt: String // YYYY-MM-DD or ""
    var note: String

    enum CodingKeys: String, CodingKey {
        case id, kind, label, remaining, total, currency, expiresAt, note
    }

    init(
        id: String,
        kind: CreditKind,
        label: String,
        remaining: Double,
        total: Double,
        currency: String = "$",
        expiresAt: String,
        note: String
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.remaining = remaining
        self.total = total
        self.currency = currency
        self.expiresAt = expiresAt
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.kind = try c.decode(CreditKind.self, forKey: .kind)
        self.label = try c.decode(String.self, forKey: .label)
        self.remaining = try c.decode(Double.self, forKey: .remaining)
        self.total = try c.decode(Double.self, forKey: .total)
        self.currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "$"
        self.expiresAt = try c.decode(String.self, forKey: .expiresAt)
        self.note = try c.decode(String.self, forKey: .note)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(label, forKey: .label)
        try c.encode(remaining, forKey: .remaining)
        try c.encode(total, forKey: .total)
        try c.encode(currency, forKey: .currency)
        try c.encode(expiresAt, forKey: .expiresAt)
        try c.encode(note, forKey: .note)
    }

    var fraction: Double {
        guard total > 0 else { return 1.0 }
        return min(1.0, max(0.0, remaining / total))
    }
}

enum CurrencyNormalizer {
    static func approximateUSD(_ amount: Double, currency: String) -> Double {
        switch currency {
        case "€": return amount * 1.165
        case "£": return amount * 1.27
        case "HK$": return amount * 0.128
        case "NT$": return amount * 0.031
        case "CA$": return amount * 0.72
        case "A$": return amount * 0.65
        case "S$": return amount * 0.74
        case "¥": return amount * 0.0067
        default: return amount
        }
    }
}

struct WorkloadItem: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var region: String
    var externalIP: String
    var monthlyCostUSD: Double
}

struct GoogleAccountRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var alias: String
    var email: String
    var plan: String
    var billingAccountId: String
    var projectId: String
    var trialUpgraded: Bool
    var monthlyBenefitActionRequired: Bool
    var lastWebSyncAt: String
    var credits: [CreditBucket]
    var workloads: [WorkloadItem]

    var canonicalEmail: String {
        GoogleEmailNormalizer.canonical(email)
    }

    var isEmptyGhost: Bool {
        email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        billingAccountId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        credits.isEmpty &&
        workloads.isEmpty
    }

    var pillLabel: String {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if AccountLabelFormatter.isAutoGeneratedAlias(trimmed, email: email) {
            return AccountLabelFormatter.defaultShortAlias(email: email, plan: plan, fallback: trimmed)
        }
        return trimmed
    }
}

enum AccountLabelFormatter {
    static func shortPlanTag(for plan: String) -> String {
        let lower = plan.lowercased()
        if lower.contains("ultra") || lower.contains("20x") {
            return "Ultra20x"
        }
        if lower.contains("pro") || lower.contains("5x") {
            return "Pro 5x"
        }
        if lower.contains("premium") || lower.contains("$40") {
            return "DevPro"
        }
        if lower.contains("free") {
            return "Free"
        }
        return ""
    }

    static func defaultShortAlias(email: String, plan: String, fallback: String = "") -> String {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let localPart = trimmedEmail.split(separator: "@", maxSplits: 1).first.map(String.init) ?? ""
        let rawSource = !localPart.isEmpty ? localPart : fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = rawSource.isEmpty ? "Acc" : String(rawSource.prefix(3))
        let tag = shortPlanTag(for: plan)
        return tag.isEmpty ? prefix : "\(prefix) \(tag)"
    }

    static func isAutoGeneratedAlias(_ alias: String, email: String) -> Bool {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.hasPrefix("主力 ") || trimmed.hasPrefix("Google 账号 ") || trimmed.hasPrefix("新账号 ") {
            return true
        }
        let localPart = email.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "@", maxSplits: 1).first.map(String.init) ?? ""
        if !localPart.isEmpty && trimmed.caseInsensitiveCompare(localPart) == .orderedSame {
            return true
        }
        return false
    }
}

enum GoogleEmailNormalizer {
    /// Canonicalizes Google emails so duplicate checks catch case differences,
    /// `googlemail.com` vs `gmail.com`, Gmail dots, and `+tag` aliases.
    static func canonical(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return trimmed
        }
        var local = String(parts[0])
        var domain = String(parts[1])
        if domain == "googlemail.com" {
            domain = "gmail.com"
        }
        if domain == "gmail.com" {
            if let plusIdx = local.firstIndex(of: "+") {
                local = String(local[..<plusIdx])
            }
            local = local.replacingOccurrences(of: ".", with: "")
        }
        return "\(local)@\(domain)"
    }
}

struct QuotaBucket: Codable, Identifiable, Equatable {
    var id: String
    var groupName: String
    var name: String
    var window: String
    var remainingFraction: Double
    var resetTimeISO: String
    var descriptionText: String
}

struct AntigravityQuotaSnapshot: Codable, Equatable {
    var fetchedAt: Date
    var buckets: [QuotaBucket]
    var errorMessage: String?

    var geminiWeekly: QuotaBucket? { buckets.first { $0.id == "gemini-weekly" } }
    var geminiFiveHour: QuotaBucket? { buckets.first { $0.id == "gemini-5h" } }
}

struct ColabLiveSnapshot: Codable, Equatable {
    var fetchedAt: Date
    var email: String?
    var balanceCU: Double?
    var usageRatePerHour: Double
    var activeAssignments: Int
    var errorMessage: String?
}

struct AccountComputedSummary: Equatable {
    var primaryCurrency: String
    var usdTotal: Double
    var usdForVPS: Double
    var usdForGeminiAPI: Double
    var colabCU: Double
    var flowCredits: Int
    var monthlyVPSBurn: Double
    var vpsRunwayMonths: Double?
    var projectedTrialUnusedUSD: Double
    var urgentExpiringCount: Int
}

struct PersistentStoreFile: Codable {
    var version: Int
    var updatedAt: String
    var accounts: [GoogleAccountRecord]
}

// MARK: - Local Persistence (Always inside ~/Library/Application Support/AgyBar)

enum LocalStore {
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("AgyBar", isDirectory: true)
    }

    static var legacySupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GoogleCreditsBar", isDirectory: true)
    }

    static var fileURL: URL {
        supportDir.appendingPathComponent("accounts.json")
    }

    static func migrateLegacyStoreIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: fileURL.path) else { return }
        let legacyAccountsURL = legacySupportDir.appendingPathComponent("accounts.json")
        guard fm.fileExists(atPath: legacyAccountsURL.path) else { return }

        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try? fm.copyItem(at: legacyAccountsURL, to: fileURL)

        let legacyProfiles = legacySupportDir.appendingPathComponent("browser-profiles", isDirectory: true)
        let newProfiles = supportDir.appendingPathComponent("browser-profiles", isDirectory: true)
        if fm.fileExists(atPath: legacyProfiles.path), !fm.fileExists(atPath: newProfiles.path) {
            try? fm.copyItem(at: legacyProfiles, to: newProfiles)
        }
    }

    static func load() -> [GoogleAccountRecord] {
        migrateLegacyStoreIfNeeded()
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PersistentStoreFile.self, from: data) else {
            return []
        }
        return decoded.accounts
    }

    static func save(_ accounts: [GoogleAccountRecord]) {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        let file = PersistentStoreFile(
            version: 1,
            updatedAt: formatter.string(from: Date()),
            accounts: accounts
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(file) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Browser Launch Argument Builders

enum BrowserLaunchArgs {
    /// Phase 1: Pure system browser launch with ZERO debugging/automation flags
    /// so Google never triggers "This browser or app may not be secure".
    static func interactiveLogin(profilePath: String, initialURL: String) -> [String] {
        [
            "--user-data-dir=\(profilePath)",
            "--no-first-run",
            "--no-default-browser-check",
            "--window-size=1100,820",
            "--new-window",
            initialURL
        ]
    }

    /// Phase 2: Headless CDP background scrape using already-persisted cookies.
    static func headlessCDP(profilePath: String, initialURL: String) -> [String] {
        [
            "--user-data-dir=\(profilePath)",
            "--no-first-run",
            "--no-default-browser-check",
            "--remote-debugging-port=0",
            "--remote-allow-origins=http://127.0.0.1",
            "--window-size=1280,900",
            "--headless=new",
            "--mute-audio",
            initialURL
        ]
    }
}
