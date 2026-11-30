import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var accounts: [GoogleAccountRecord] = []
    @Published var selectedAccountId: UUID?
    @Published var agyQuota: AntigravityQuotaSnapshot?
    @Published var colabLive: ColabLiveSnapshot?
    @Published var isRefreshingCLI: Bool = false
    @Published var toastMessage: String?

    let webSync = AccountWebSyncController()
    private var matrixWindow: NSWindow?

    init() {
        self.accounts = LocalStore.load()
        self.selectedAccountId = accounts.first?.id
    }

    var selectedAccount: GoogleAccountRecord? {
        if let id = selectedAccountId, let found = accounts.first(where: { $0.id == id }) {
            return found
        }
        return accounts.first
    }

    var menuBarTitle: String {
        let totalUSD = accounts.reduce(0.0) { $0 + Parsers.computeSummary(for: $1).usdForVPS }
        var parts: [String] = []
        if totalUSD > 0 {
            parts.append("$\(Int(totalUSD.rounded()))")
        }
        if let wk = agyQuota?.geminiWeekly {
            parts.append("\(Int((wk.remainingFraction * 100).rounded()))%")
        }
        if let colab = colabLive, colab.activeAssignments > 0 {
            parts.append("🔥GPU:\(colab.activeAssignments)")
        }
        return parts.isEmpty ? "Credits" : parts.joined(separator: " · ")
    }

    func refreshLocalCLIs() {
        guard !isRefreshingCLI else { return }
        isRefreshingCLI = true
        Task {
            async let agy = LocalCLIProbe.fetchAntigravityQuota()
            async let colab = LocalCLIProbe.fetchColabStatus()
            let (agyRes, colabRes) = await (agy, colab)
            self.agyQuota = agyRes
            self.colabLive = colabRes

            // Auto-sync live Colab CU into matching account record
            if let cu = colabRes.balanceCU, let email = colabRes.email {
                if let idx = accounts.firstIndex(where: { $0.email.lowercased() == email.lowercased() }) {
                    if let cIdx = accounts[idx].credits.firstIndex(where: { $0.kind == .colabCU }) {
                        accounts[idx].credits[cIdx].remaining = cu
                        accounts[idx].credits[cIdx].total = max(accounts[idx].credits[cIdx].total, cu)
                    } else {
                        accounts[idx].credits.append(CreditBucket(
                            id: "colab-live",
                            kind: .colabCU,
                            label: "Google Colab 算力分 (实时)",
                            remaining: cu,
                            total: cu,
                            expiresAt: "",
                            note: "由本地 colab usage 自动同步"
                        ))
                    }
                    LocalStore.save(accounts)
                }
            }
            self.isRefreshingCLI = false
        }
    }

    func addNewAccountAndLogin() {
        let newAcc = GoogleAccountRecord(
            id: UUID(),
            alias: "Google 账号 \(accounts.count + 1)",
            email: "",
            plan: "Google AI / GCP",
            billingAccountId: "",
            projectId: "",
            trialUpgraded: false,
            monthlyBenefitActionRequired: false,
            lastWebSyncAt: "",
            credits: [],
            workloads: []
        )
        accounts.append(newAcc)
        selectedAccountId = newAcc.id
        LocalStore.save(accounts)
        syncAccountViaWeb(newAcc, autoStart: false)
    }

    func syncAccountViaWeb(_ account: GoogleAccountRecord, autoStart: Bool = true) {
        webSync.openLoginAndSync(for: account, autoStartSync: autoStart) { [weak self] result in
            guard let self else { return }
            guard let idx = self.accounts.firstIndex(where: { $0.id == account.id }) else { return }

            if let email = result.detectedEmail, !email.isEmpty {
                self.accounts[idx].email = email
                if self.accounts[idx].alias.hasPrefix("Google 账号 ") {
                    self.accounts[idx].alias = email.components(separatedBy: "@").first ?? self.accounts[idx].alias
                }
            }
            if let bid = result.detectedBillingId, !bid.isEmpty {
                self.accounts[idx].billingAccountId = bid
            }
            if !result.gcpCredits.isEmpty {
                // Replace old GCP trial / monthly grants cleanly while preserving Colab, Flow, Free API
                self.accounts[idx].credits.removeAll { $0.kind == .gcpFreeTrial || $0.kind == .gdpMonthlyCredit }
                self.accounts[idx].credits.insert(contentsOf: result.gcpCredits, at: 0)
            }
            if let actionReq = result.benefitsActionRequired {
                self.accounts[idx].monthlyBenefitActionRequired = actionReq
            }
            if let flow = result.flowCredits {
                if let fIdx = self.accounts[idx].credits.firstIndex(where: { $0.kind == .aiCredits }) {
                    self.accounts[idx].credits[fIdx].remaining = flow.remaining
                    if !flow.resetDate.isEmpty { self.accounts[idx].credits[fIdx].expiresAt = flow.resetDate }
                } else {
                    self.accounts[idx].credits.append(CreditBucket(
                        id: "flow-live",
                        kind: .aiCredits,
                        label: "Google One / Flow 月度 AI 积分",
                        remaining: flow.remaining,
                        total: max(25000, flow.remaining),
                        expiresAt: flow.resetDate,
                        note: "自动同步自 flow.google.com"
                    ))
                }
            }
            let df = DateFormatter()
            df.dateFormat = "MM-dd HH:mm"
            self.accounts[idx].lastWebSyncAt = df.string(from: Date())
            LocalStore.save(self.accounts)
            self.showToast(result.summaryMessage)
            self.refreshLocalCLIs()
        }
    }

    func deleteAccount(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        selectedAccountId = accounts.first?.id
        LocalStore.save(accounts)
    }

    func showScopeMatrixWindow() {
        if let existing = matrixWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Google 赠金与额度 2026 可用范围速查表"
        win.contentView = NSHostingView(rootView: ScopeMatrixWindowView())
        win.center()
        win.isReleasedWhenClosed = false
        self.matrixWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if toastMessage == msg { toastMessage = nil }
        }
    }
}

// MARK: - Menu Bar Popover UI (CodexBar-Inspired Native macOS Craft)

struct MenuBarPopoverView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let toast = state.toastMessage {
                        Text(toast)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                    }

                    antigravitySection
                    colabLiveSection
                    accountCreditsSection
                }
                .padding(14)
            }
            Divider()
            footerBar
        }
        .frame(width: 410, height: 610)
        .onAppear {
            if state.agyQuota == nil {
                state.refreshLocalCLIs()
            }
        }
    }

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(red: 0.15, green: 0.39, blue: 0.92))
                    Text("Google Credits Bar")
                        .font(.system(size: 14, weight: .bold))
                }
                Spacer()
                Button {
                    state.refreshLocalCLIs()
                } label: {
                    if state.isRefreshingCLI {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help("刷新本机 Antigravity 与 Colab 实时配额")

                Button {
                    state.addNewAccountAndLogin()
                } label: {
                    Label("添加账号", systemImage: "person.badge.plus")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !state.accounts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.accounts) { acc in
                            let selected = state.selectedAccount?.id == acc.id
                            Button {
                                state.selectedAccountId = acc.id
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(acc.monthlyBenefitActionRequired ? Color.orange : Color.green)
                                        .frame(width: 6, height: 6)
                                    Text(acc.alias)
                                        .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    selected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08),
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var antigravitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Antigravity 实时配额", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("agy /usage")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            if let agy = state.agyQuota, !agy.buckets.isEmpty {
                VStack(spacing: 7) {
                    ForEach(agy.buckets.filter { $0.id == "gemini-5h" || $0.id == "gemini-weekly" || $0.id == "3p-weekly" }) { b in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(labelForBucket(b))
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                Text(Parsers.formatResetCountdown(b.resetTimeISO))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Text(String(format: "%.0f%%", b.remainingFraction * 100))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(quotaColor(b.remainingFraction))
                            }
                            ProgressView(value: b.remainingFraction)
                                .tint(quotaColor(b.remainingFraction))
                        }
                    }
                }
            } else {
                Text(state.agyQuota?.errorMessage ?? "正在读取本机 agy 配额...")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
    }

    private var colabLiveSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Label("Colab 云端算力", systemImage: "cpu")
                        .font(.system(size: 12, weight: .semibold))
                    if let c = state.colabLive, c.activeAssignments > 0 {
                        Text("运行中 \(c.activeAssignments) 台")
                            .font(.system(size: 10.5, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(.red)
                    } else {
                        Text("0 台挂机")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
                Text(state.colabLive?.email ?? "本机 colab CLI")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let cu = state.colabLive?.balanceCU {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(String(format: "%.0f CU", cu))
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.02))
                    Text(String(format: "%.2f/hr", state.colabLive?.usageRatePerHour ?? 0))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(state.colabLive?.errorMessage ?? "读取中...")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
    }

    @ViewBuilder
    private var accountCreditsSection: some View {
        if let acc = state.selectedAccount {
            let summary = Parsers.computeSummary(for: acc)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(acc.email.isEmpty ? acc.alias : acc.email)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("\(acc.plan) · \(acc.trialUpgraded ? "正式结算" : "试用保护态")")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        state.syncAccountViaWeb(acc, autoStart: true)
                    } label: {
                        Label("自动同步", systemImage: "bolt.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                // Dual bucket headline: VPS vs Gemini API
                HStack(spacing: 8) {
                    miniKPI(title: "可用于 VPS", value: String(format: "$%.0f", summary.usdForVPS), badge: "VPS ✅", color: Color(red: 0.15, green: 0.39, blue: 0.92))
                    miniKPI(title: "可用于 Gemini API", value: String(format: "$%.0f", summary.usdForGeminiAPI), badge: "API ✅", color: Color(red: 0.02, green: 0.59, blue: 0.41))
                }

                if acc.monthlyBenefitActionRequired {
                    HStack(spacing: 6) {
                        Image(systemName: "gift.fill").foregroundStyle(.orange)
                        Text("检测到本月 Ultra/Pro 赠金待领取，点击前往 Apply")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Button("去领") {
                            NSWorkspace.shared.open(URL(string: "https://me.developers.google.com/benefits")!)
                        }
                        .controlSize(.mini)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }

                // VPS Runway summary
                if summary.monthlyVPSBurn > 0, let runway = summary.vpsRunwayMonths {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VPS 月耗 $\(String(format: "%.2f", summary.monthlyVPSBurn)) · 存量可跑约 \(String(format: "%.1f", runway)) 个月")
                                .font(.system(size: 11.5, weight: .semibold))
                            if summary.projectedTrialUnusedUSD > 10 {
                                Text("90天试用预计闲置 ~$\(Int(summary.projectedTrialUnusedUSD))（2026-11-16起仅限云基建）")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(9)
                    .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                // Individual credit cards with clear scope pills
                ForEach(acc.credits) { c in
                    creditRowCard(c)
                }
            }
        } else {
            VStack(spacing: 10) {
                Text("还没有绑定 Google 账号")
                    .font(.system(size: 13, weight: .semibold))
                Text("点右上角「添加账号」登录一次，即可自动读取 GCP $300/$100 赠金、Colab 与 Flow 积分并标注可用范围。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("⚡ 登录我的第一个 Google 账号") {
                    state.addNewAccountAndLogin()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private func miniKPI(title: String, value: String, badge: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Spacer()
                Text(badge).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(color)
            }
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
    }

    private func creditRowCard(_ c: CreditBucket) -> some View {
        let days = Parsers.daysUntil(c.expiresAt)
        let exp = Parsers.expiryBadgeText(days: days)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.kind.badgeTitle)
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(c.kind.tintColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(c.kind.tintColor)

                Text(c.label)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(exp.text)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(exp.level == "danger" ? .red : (exp.level == "warn" ? .orange : .secondary))
            }

            HStack(alignment: .firstTextBaseline) {
                Text(formattedAmount(c))
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                Spacer()
                if c.kind.showsMonetaryScopePills {
                    scopePill("VPS", allowed: c.kind.coversVPS)
                    scopePill("API", allowed: c.kind.coversGeminiAPI)
                } else {
                    Text(c.kind.resourceRoleTag)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(c.kind.tintColor.opacity(0.12), in: Capsule())
                        .foregroundStyle(c.kind.tintColor)
                }
            }

            if c.kind.unit != "FREE" {
                ProgressView(value: c.fraction)
                    .tint(c.kind.tintColor)
            }

            Text("✅ \(c.kind.allowedSummary)")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if let warning = c.kind.warningSummary {
                Text("❌ \(warning)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red.opacity(0.85))
                    .lineLimit(2)
            } else if let tip = c.kind.tipSummary {
                Text("💡 \(tip)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    private func scopePill(_ label: String, allowed: Bool) -> some View {
        Text("\(label) \(allowed ? "✅" : "❌")")
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((allowed ? Color.green : Color.red).opacity(0.1), in: Capsule())
            .foregroundStyle(allowed ? .green : .red)
    }

    private func formattedAmount(_ c: CreditBucket) -> String {
        switch c.kind.unit {
        case "USD": return String(format: "$%.2f / $%.0f", c.remaining, c.total)
        case "FREE": return "免费层 ($0 消耗)"
        default: return "\(Int(c.remaining.rounded())) \(c.kind.unit)"
        }
    }

    private func labelForBucket(_ b: QuotaBucket) -> String {
        if b.id == "gemini-5h" { return "Gemini 5小时配额" }
        if b.id == "gemini-weekly" { return "Gemini 周配额" }
        if b.id == "3p-weekly" { return "Claude / GPT 周配额" }
        return "\(b.groupName) · \(b.window)"
    }

    private func quotaColor(_ fraction: Double) -> Color {
        if fraction <= 0.15 { return .red }
        if fraction <= 0.35 { return .orange }
        return .green
    }

    private var footerBar: some View {
        HStack {
            Button {
                state.showScopeMatrixWindow()
            } label: {
                Label("2026 范围速查", systemImage: "tablecells")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)

            Spacer()

            if let acc = state.selectedAccount, !acc.billingAccountId.isEmpty {
                Button("GCP Credits ↗") {
                    if let url = URL(string: "https://console.cloud.google.com/billing/\(acc.billingAccountId)/credits/all") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
            }

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

// MARK: - 2026 Eligibility Scope Matrix Window

struct ScopeMatrixWindowView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Google AI / GCP 六大赠金与额度可用范围速查（2026 最新政策）")
                    .font(.title3.bold())
                Text("⚠️ 重点提醒：自 2026-11-16 起，新开通的 GCP $300 试用金仅可用于 VPS 等常规云服务，不再覆盖 Gemini API / Vertex AI；大模型付费调用请使用每月 $100/$40/$10 Ultra/Pro 赠金（每笔 12 个月有效）。")
                    .font(.callout)
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                ForEach(CreditKind.allCases) { kind in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(kind.badgeTitle)
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(kind.tintColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(kind.tintColor)
                            Text(kind.displayName).font(.headline)
                            Spacer()
                            if kind.showsMonetaryScopePills {
                                Text("VPS \(kind.coversVPS ? "✅" : "❌") · Gemini API \(kind.coversGeminiAPI ? "✅" : "❌")")
                                    .font(.caption.bold())
                            } else {
                                Text(kind.resourceRoleTag)
                                    .font(.caption.bold())
                                    .foregroundStyle(kind.tintColor)
                            }
                        }
                        Text("有效期：\(kind.validitySummary)").font(.caption).foregroundStyle(.secondary)
                        Text("✅ 可用：\(kind.allowedSummary)").font(.callout)
                        if let warning = kind.warningSummary {
                            Text("❌ 注意/排除：\(warning)").font(.callout).foregroundStyle(.red)
                        }
                        if let tip = kind.tipSummary {
                            Text("💡 提示：\(tip)").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(18)
        }
    }
}
