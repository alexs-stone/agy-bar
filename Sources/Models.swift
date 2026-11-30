import Foundation
import SwiftUI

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
        case .gcpAlwaysFree: return "GCP Always Free 永久免费机"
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

    var validitySummary: String {
        switch self {
        case .gcpFreeTrial: return "90 天有效，过期清零，VPS 等基建优先抵扣"
        case .gdpMonthlyCredit: return "每笔 12 个月有效，每月可叠加，优先扣最早到期"
        case .colabCU: return "90 天有效可叠加（T4 ~1.15 / L4 ~1.94 CU/h）"
        case .aiCredits: return "按月重置不结转（Ultra 20x 含 25,000/月）"
        case .aiStudioFree: return "长期免费（按分钟/日限速，0 消耗赠金）"
        case .gcpAlwaysFree: return "升级正式账号后长期有效，不扣赠金"
        }
    }

    var allowedSummary: String {
        switch self {
        case .gcpFreeTrial: return "Compute Engine VPS、30GB 标准盘、Standard 200GB 流量、Cloud Run"
        case .gdpMonthlyCredit: return "全部 GCP 云服务（含 VPS）+ Gemini API 付费层（Neon/Carbon）+ Vertex AI"
        case .colabCU: return "云端 GPU（T4/L4/A100/H100）与 TPU、ComfyUI/Blender 渲染"
        case .aiCredits: return "Google Flow（Veo 视频 / Imagen 生图）、Whisk"
        case .aiStudioFree: return "gemini-4-hydrogen / gemini-3.8-flash 免费调用（接 PAL / gemini-api）"
        case .gcpAlwaysFree: return "美区 3 选 1（us-west1/central1/east1）1 台 e2-micro + 30GB 标准盘"
        }
    }

    var excludedSummary: String {
        switch self {
        case .gcpFreeTrial: return "不可用于 Gemini API / Vertex AI（2026-11-16 新规排除）；未升级不可开 GPU"
        case .gdpMonthlyCredit: return "每月需在 me.developers.google.com/benefits 确认 Apply 绑定结算账号"
        case .colabCU: return "不可做 24×7 公网 VPS，不可抵扣 GCP 账单或 Gemini API"
        case .aiCredits: return "不可抵扣 VPS/API；Antigravity 建议把 AI Credit Overages 设为 Never"
        case .aiStudioFree: return "gemini-4-neon / gemini-4-carbon 免费层限额为 0"
        case .gcpAlwaysFree: return "台湾/东京等非美区不免费；Balanced/SSD 盘或闲置静态 IP 会收费"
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
    var expiresAt: String // YYYY-MM-DD or ""
    var note: String

    var fraction: Double {
        guard total > 0 else { return 1.0 }
        return min(1.0, max(0.0, remaining / total))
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

// MARK: - Local Persistence (Always inside ~/Library/Application Support/GoogleCreditsBar)

enum LocalStore {
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GoogleCreditsBar", isDirectory: true)
    }

    static var fileURL: URL {
        supportDir.appendingPathComponent("accounts.json")
    }

    static func load() -> [GoogleAccountRecord] {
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
