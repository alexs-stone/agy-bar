import AppKit
import Foundation
import SwiftUI

// MARK: - Appearance Mode (System / Light / Dark) & Bilingual Language (ZH / EN)

enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    func title(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.system, .zh): return "跟随系统"
        case (.light, .zh):  return "浅色"
        case (.dark, .zh):   return "深色"
        case (.system, .en): return "Auto"
        case (.light, .en):  return "Light"
        case (.dark, .en):   return "Dark"
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max.fill"
        case .dark:   return "moon.fill"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }

    var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }

    private static let defaultsKey = "AgyBar.appearanceMode"

    static func loadSaved() -> AppAppearanceMode {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let mode = AppAppearanceMode(rawValue: raw) {
            return mode
        }
        return .system
    }

    static func save(_ mode: AppAppearanceMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: defaultsKey)
    }
}

enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case zh = "zh"
    case en = "en"

    var id: String { rawValue }

    var switchActionTitle: String {
        switch self {
        case .zh: return "English"
        case .en: return "简体中文"
        }
    }

    var toggled: AppLanguage {
        self == .zh ? .en : .zh
    }

    private static let defaultsKey = "AgyBar.language"

    static func loadSaved() -> AppLanguage {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let lang = AppLanguage(rawValue: raw) {
            return lang
        }
        let pref = Locale.preferredLanguages.first?.lowercased() ?? "zh"
        return pref.hasPrefix("zh") ? .zh : .en
    }

    static func save(_ lang: AppLanguage) {
        UserDefaults.standard.set(lang.rawValue, forKey: defaultsKey)
    }
}

// MARK: - Concise Bilingual Copy Helpers

extension AppSkin {
    func label(_ lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.rings, .zh):     return "健康环"
        case (.editorial, .zh): return "瑞士极简"
        case (.cockpit, .zh):   return "晶透座舱"
        case (.rings, .en):     return "Rings"
        case (.editorial, .en): return "Minimal"
        case (.cockpit, .en):   return "Cockpit"
        }
    }
}

extension CreditKind {
    func badgeTitle(_ lang: AppLanguage) -> String {
        if lang == .zh { return badgeTitle }
        switch self {
        case .gcpFreeTrial:     return "GCP Trial"
        case .gdpMonthlyCredit: return "Monthly AI"
        case .gcpOtherCredit:   return "Other GCP Credit"
        case .colabCU:          return "Colab GPU"
        case .aiCredits:        return "Flow Credits"
        case .aiStudioFree:     return "Free API"
        case .gcpAlwaysFree:    return "Free VPS"
        }
    }

    func displayName(_ lang: AppLanguage) -> String {
        if lang == .zh { return displayName }
        switch self {
        case .gcpFreeTrial:     return "GCP $300 Welcome Trial"
        case .gdpMonthlyCredit: return "Monthly Gen AI & Cloud Credit"
        case .gcpOtherCredit:   return "GCP Credit (scope unconfirmed)"
        case .colabCU:          return "Google Colab Compute Units"
        case .aiCredits:        return "Google Flow Monthly AI Credits"
        case .aiStudioFree:     return "AI Studio Free Tier API Key"
        case .gcpAlwaysFree:    return "GCP Always Free VPS (e2-micro)"
        }
    }

    func cleanRoleTag(_ lang: AppLanguage) -> String {
        if lang == .zh { return cleanRoleTag }
        switch self {
        case .gcpFreeTrial:     return "Infra Only"
        case .gdpMonthlyCredit: return "All-in-One"
        case .gcpOtherCredit:   return "Scope unknown"
        case .colabCU:          return "GPU / TPU"
        case .aiCredits:        return "Veo / Imagen"
        case .aiStudioFree:     return "Free API"
        case .gcpAlwaysFree:    return "Always Free"
        }
    }

    func freeSpecHeadline(_ lang: AppLanguage) -> String? {
        switch (self, lang) {
        case (.aiStudioFree, .zh):  return "5~30 RPM · 20~14.4K/天 ($0)"
        case (.aiStudioFree, .en):  return "5~30 RPM · 20~14.4K/day ($0)"
        case (.gcpAlwaysFree, .zh): return "e2-micro · 2C / 1G / 30G 标准盘"
        case (.gcpAlwaysFree, .en): return "e2-micro · 2C / 1G / 30G HDD"
        default: return nil
        }
    }

    func noExpiryBadgeLabel(_ lang: AppLanguage) -> String {
        if lang == .zh { return noExpiryBadgeLabel }
        switch self {
        case .aiStudioFree:  return "Daily Reset"
        case .gcpAlwaysFree: return "$0 / mo"
        case .aiCredits:     return "Monthly"
        case .colabCU:       return "90d Rolling"
        case .gcpFreeTrial, .gdpMonthlyCredit: return "Active"
        case .gcpOtherCredit: return "Expiry unknown"
        }
    }

    func validitySummary(_ lang: AppLanguage) -> String {
        if lang == .zh { return validitySummary }
        switch self {
        case .gcpFreeTrial:     return "Valid 90 days; infra spend deducted first"
        case .gdpMonthlyCredit: return "Valid 12 months each, stackable, oldest used first"
        case .gcpOtherCredit:   return "Subject to this grant's expiry date and terms"
        case .colabCU:          return "Valid 90 days stackable (T4 ~1.15 / L4 ~1.94 CU/h)"
        case .aiCredits:        return "Resets monthly (Ultra 20x includes 25,000/mo)"
        case .aiStudioFree:     return "Free forever on unbilled project (resets midnight PT)"
        case .gcpAlwaysFree:    return "$0/mo forever after FreeTrialUpgrade"
        }
    }

    func allowedSummary(_ lang: AppLanguage) -> String {
        if lang == .zh { return allowedSummary }
        switch self {
        case .gcpFreeTrial:     return "Compute Engine VPS, 30GB pd-standard, Standard 200GB egress, Cloud Run"
        case .gdpMonthlyCredit: return "All GCP services (incl. VPS) + Paid Gemini API (Neon/Carbon) + Vertex AI"
        case .gcpOtherCredit:   return "Eligible services unconfirmed; excluded from confirmed coverage"
        case .colabCU:          return "Cloud GPUs (T4 ~1.15 / L4 ~1.94 / A100 ~12 CU/h) & TPUs"
        case .aiCredits:        return "Google Flow (Veo video / Imagen image), Whisk"
        case .aiStudioFree:     return "Hydrogen / 3.8 Flash: 5 RPM · 20/d | 3.5 Lite: 15 RPM · 500/d | Gemma 4: 14.4K/d"
        case .gcpAlwaysFree:    return "e2-micro (2 shared vCPU + 1GB RAM + 30GB pd-standard + Standard 200GB) in US-West/Central/East"
        }
    }

    func warningSummary(_ lang: AppLanguage) -> String? {
        if lang == .zh { return warningSummary }
        switch self {
        case .gcpFreeTrial:  return "Excludes Gemini API & Vertex AI (Nov 16, 2026 rule)"
        case .gcpAlwaysFree: return "US 3 regions + pd-standard HDD only; Tokyo/SSD/idle static IP bills"
        case .gcpOtherCredit: return "Check this grant's eligible services and terms"
        default: return nil
        }
    }

    func tipSummary(_ lang: AppLanguage) -> String? {
        if lang == .zh { return tipSummary }
        switch self {
        case .gdpMonthlyCredit: return "Click Apply monthly on Developer Benefits to claim"
        case .colabCU:          return "Run colab stop after jobs to prevent idle GPU drain"
        case .aiCredits:        return "Set AI Credit Overages = Never in Antigravity settings"
        case .aiStudioFree:     return "Neon / Carbon / Pro have 0 free RPD (use monthly credit project)"
        case .gcpFreeTrial, .gcpOtherCredit, .gcpAlwaysFree: return nil
        }
    }
}

extension WorkloadItem {
    func resolvedSpecHeadline(_ lang: AppLanguage) -> String {
        if lang == .zh { return resolvedSpecHeadline }
        let raw = resolvedSpecHeadline
        return raw
            .replacingOccurrences(of: "标准盘", with: "HDD")
            .replacingOccurrences(of: "永久免费实例", with: "Always Free")
            .replacingOccurrences(of: "云服务器", with: "VM")
    }

    func resolvedRegionLabel(_ lang: AppLanguage) -> String {
        if lang == .zh { return resolvedRegionLabel }
        let r = region.trimmingCharacters(in: .whitespacesAndNewlines)
        if r.hasPrefix("asia-northeast1") { return "Tokyo \(r)" }
        if r.hasPrefix("asia-northeast2") { return "Osaka \(r)" }
        if r.hasPrefix("asia-east1")      { return "Taiwan \(r)" }
        if r.hasPrefix("asia-east2")      { return "Hong Kong \(r)" }
        if r.hasPrefix("asia-southeast1") { return "Singapore \(r)" }
        if r.hasPrefix("us-west1")        { return "US Oregon \(r)" }
        if r.hasPrefix("us-central1")     { return "US Iowa \(r)" }
        if r.hasPrefix("us-east1")        { return "US S.Carolina \(r)" }
        return r.isEmpty ? "GCP Compute Engine" : r
    }
}

enum L10n {
    static func tr(_ lang: AppLanguage, zh: String, en: String) -> String {
        lang == .zh ? zh : en
    }

    static func expiryBadge(days: Int?, kind: CreditKind, lang: AppLanguage) -> (text: String, level: String) {
        guard let d = days else {
            return (kind.noExpiryBadgeLabel(lang), "none")
        }
        if d < 0 {
            return (lang == .zh ? "过期 \(-d)天" : "Exp \(-d)d", "expired")
        }
        let txt = lang == .zh ? "剩 \(d)天" : "\(d)d left"
        if d <= 14 { return (txt, "danger") }
        if d <= 30 { return (txt, "warn") }
        return (txt, "ok")
    }

    static func bucketName(_ id: String, fallback: String, lang: AppLanguage) -> String {
        switch (id, lang) {
        case ("gemini-5h", .zh):     return "Gemini 5小时"
        case ("gemini-weekly", .zh): return "Gemini 周配额"
        case ("3p-5h", .zh):         return "Claude/GPT 5小时"
        case ("3p-weekly", .zh):     return "Claude/GPT 周配额"
        case ("gemini-5h", .en):     return "Gemini 5h"
        case ("gemini-weekly", .en): return "Gemini Weekly"
        case ("3p-5h", .en):         return "Claude/GPT 5h"
        case ("3p-weekly", .en):     return "Claude/GPT Weekly"
        default: return fallback
        }
    }
}
