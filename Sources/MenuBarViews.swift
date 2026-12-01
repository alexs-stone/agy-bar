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
    private var pendingNewAccount: GoogleAccountRecord?

    init() {
        // Auto-prune any leftover empty ghost records and orphaned browser profiles on startup
        let loaded = LocalStore.load().filter { !$0.isEmptyGhost }
        self.accounts = loaded
        self.selectedAccountId = loaded.first?.id
        LocalStore.save(loaded)
        AccountWebSyncController.pruneOrphanedProfiles(keeping: Set(loaded.map(\.id)))
    }

    var selectedAccount: GoogleAccountRecord? {
        if let id = selectedAccountId, let found = accounts.first(where: { $0.id == id }) {
            return found
        }
        return accounts.first
    }

    var menuBarTitle: String {
        var parts: [String] = []
        if let syncBadge = webSync.shortMenuBarStatus {
            parts.append(syncBadge)
        }
        let totalUSD = Parsers.computeMenuBarTotalVPSUSD(for: accounts)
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

            if let cu = colabRes.balanceCU, let email = colabRes.email {
                let targetCanon = GoogleEmailNormalizer.canonical(email)
                if !targetCanon.isEmpty,
                   let idx = accounts.firstIndex(where: { $0.canonicalEmail == targetCanon }) {
                    if let cIdx = accounts[idx].credits.firstIndex(where: { $0.kind == .colabCU }) {
                        accounts[idx].credits[cIdx].remaining = cu
                        accounts[idx].credits[cIdx].total = max(accounts[idx].credits[cIdx].total, cu)
                    } else {
                        accounts[idx].credits.append(CreditBucket(
                            id: "colab-live-\(accounts[idx].id.uuidString.prefix(6))",
                            kind: .colabCU,
                            label: "Google Colab 计算单元 (实时)",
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

    /// Opens a genuine system browser (Brave / Chrome / Edge) with a fresh isolated profile directory.
    /// Does not persist any account record until login + duplicate check succeed.
    func addNewAccountAndLogin() {
        if let prevPending = pendingNewAccount {
            AccountWebSyncController.removeIsolatedProfile(for: prevPending.id)
        }
        let draft = GoogleAccountRecord(
            id: UUID(),
            alias: "新账号 \(accounts.count + 1)",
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
        self.pendingNewAccount = draft
        syncAccountViaWeb(draft, forceInteractiveLogin: true, wipeSessionFirst: false)
    }

    func syncAccountViaWeb(
        _ account: GoogleAccountRecord,
        forceInteractiveLogin: Bool = false,
        wipeSessionFirst: Bool = false
    ) {
        webSync.startSync(
            for: account,
            forceInteractiveLogin: forceInteractiveLogin,
            wipeSessionFirst: wipeSessionFirst,
            onCheckDuplicateEmail: { [weak self] detectedEmail in
                guard let self else { return nil }
                return Parsers.findDuplicateEmailAccount(
                    email: detectedEmail,
                    excludingId: account.id,
                    in: self.accounts
                )
            },
            onResolveDuplicateKeepExisting: { [weak self] existing in
                guard let self else { return }
                if self.pendingNewAccount?.id == account.id {
                    self.pendingNewAccount = nil
                }
                if self.accounts.contains(where: { $0.id == account.id }) {
                    self.accounts.removeAll { $0.id == account.id }
                    LocalStore.save(self.accounts)
                }
                self.selectedAccountId = existing.id
                AccountWebSyncController.removeIsolatedProfile(for: account.id)
                self.showToast("已切回「\(existing.alias)」，重复登录已清理")
            },
            onLoginCancelledForNewAccount: { [weak self] in
                guard let self else { return }
                if self.pendingNewAccount?.id == account.id {
                    let cancelId = account.id
                    self.pendingNewAccount = nil
                    AccountWebSyncController.removeIsolatedProfile(for: cancelId)
                }
            },
            onComplete: { [weak self] result in
                guard let self else { return }

                if let email = result.detectedEmail,
                   let dup = Parsers.findDuplicateEmailAccount(email: email, excludingId: account.id, in: self.accounts) {
                    if self.pendingNewAccount?.id == account.id {
                        self.pendingNewAccount = nil
                    }
                    self.accounts.removeAll { $0.id == account.id }
                    self.selectedAccountId = dup.id
                    LocalStore.save(self.accounts)
                    AccountWebSyncController.removeIsolatedProfile(for: account.id)
                    self.showToast("⚠️ \(email) 已存在于「\(dup.alias)」，已自动去重")
                    return
                }

                let idx: Int
                if let existingIdx = self.accounts.firstIndex(where: { $0.id == account.id }) {
                    idx = existingIdx
                } else {
                    var toInsert = self.pendingNewAccount?.id == account.id ? self.pendingNewAccount! : account
                    let resolvedPlan = (result.detectedPlan?.isEmpty == false) ? result.detectedPlan! : toInsert.plan
                    toInsert.plan = resolvedPlan
                    if let email = result.detectedEmail, !email.isEmpty {
                        toInsert.email = email
                        toInsert.alias = AccountLabelFormatter.defaultShortAlias(
                            email: email,
                            plan: resolvedPlan,
                            fallback: toInsert.alias
                        )
                    }
                    self.accounts.append(toInsert)
                    self.pendingNewAccount = nil
                    idx = self.accounts.count - 1
                    self.selectedAccountId = toInsert.id
                }

                if let plan = result.detectedPlan, !plan.isEmpty {
                    self.accounts[idx].plan = plan
                }
                if let email = result.detectedEmail, !email.isEmpty {
                    self.accounts[idx].email = email
                }
                let activeEmail = self.accounts[idx].email
                let activePlan = self.accounts[idx].plan
                if AccountLabelFormatter.isAutoGeneratedAlias(self.accounts[idx].alias, email: activeEmail) {
                    self.accounts[idx].alias = AccountLabelFormatter.defaultShortAlias(
                        email: activeEmail,
                        plan: activePlan,
                        fallback: self.accounts[idx].alias
                    )
                }
                if let bid = result.detectedBillingId, !bid.isEmpty {
                    self.accounts[idx].billingAccountId = bid
                }
                if let upg = result.detectedTrialUpgraded {
                    self.accounts[idx].trialUpgraded = upg
                }
                if !result.gcpCredits.isEmpty {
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
                            id: "flow-live-\(self.accounts[idx].id.uuidString.prefix(6))",
                            kind: .aiCredits,
                            label: "Google Flow 月度 AI 积分",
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
            },
            onError: { [weak self] errMsg in
                self?.showToast("⚠️ \(errMsg)")
            }
        )
    }

    func updateAccountPlan(_ acc: GoogleAccountRecord, plan: String) {
        guard let idx = accounts.firstIndex(where: { $0.id == acc.id }) else { return }
        accounts[idx].plan = plan
        accounts[idx].alias = AccountLabelFormatter.defaultShortAlias(
            email: accounts[idx].email,
            plan: plan,
            fallback: accounts[idx].alias
        )
        LocalStore.save(accounts)
        showToast("已切换档位：\(accounts[idx].alias)")
    }

    func promptRenameAccount(_ acc: GoogleAccountRecord) {
        let alert = NSAlert()
        alert.messageText = "修改账号备注名"
        alert.informativeText = acc.email.isEmpty ? "为当前账号设置好记的名称：" : "账号邮箱：\(acc.email)"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = acc.alias
        alert.accessoryView = input
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let trimmed = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let idx = accounts.firstIndex(where: { $0.id == acc.id }) {
                accounts[idx].alias = trimmed
                LocalStore.save(accounts)
            }
        }
    }

    func confirmAndDeleteAccount(_ acc: GoogleAccountRecord) {
        if acc.isEmptyGhost {
            deleteAccount(acc.id)
            showToast("已移除空白账号「\(acc.alias)」")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定删除账号「\(acc.alias)」？"
        alert.informativeText = "这会从本地列表中移除 \(acc.email.isEmpty ? acc.alias : acc.email)，并彻底清理该账号的独立浏览器登录目录（不影响你自己的日常浏览器）。"
        alert.addButton(withTitle: "删除账号")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            deleteAccount(acc.id)
            showToast("已删除账号「\(acc.alias)」")
        }
    }

    func deleteAccount(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        if selectedAccountId == id {
            selectedAccountId = accounts.first?.id
        }
        LocalStore.save(accounts)
        AccountWebSyncController.removeIsolatedProfile(for: id)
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
        win.title = "Agy Bar — 2026 赠金与额度可用范围速查表"
        win.contentView = NSHostingView(rootView: ScopeMatrixWindowView(state: self))
        win.center()
        win.isReleasedWhenClosed = false
        self.matrixWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if toastMessage == msg { toastMessage = nil }
        }
    }

    func copySkillInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CompanionSkillConfig.installCommand, forType: .string)
        showToast("✅ 已复制「薅干谷歌」Skill 安装命令！终端运行后可让 Agy/Claude/Codex 指导领取")
    }

    func copySkillStarterPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CompanionSkillConfig.agentStarterPrompt, forType: .string)
        showToast("✅ 已复制唤醒词！直接粘贴给 Agy / Claude Code / Codex 即可开始领取")
    }

    func openSkillGuideRepo() {
        if let url = URL(string: CompanionSkillConfig.skillRepoURL) {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Menu Bar Popover UI

struct MenuBarPopoverView: View {
    @ObservedObject var state: AppState
    @ObservedObject var webSync: AccountWebSyncController

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if webSync.isSyncing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(webSync.statusText)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(2)
                            Spacer()
                            Button("取消") {
                                webSync.cancelActiveSync()
                            }
                            .controlSize(.mini)
                        }
                        .padding(9)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    } else if let toast = state.toastMessage {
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
        .frame(width: 416, height: 625)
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
                    AgyBrandMarkView()
                    Text("Agy Bar")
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
                .disabled(webSync.isSyncing)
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
                                    Text(acc.pillLabel)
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
                            .contextMenu {
                                Menu("🏷️ 设置订阅档位") {
                                    Button("Ultra20x") { state.updateAccountPlan(acc, plan: "Google AI Ultra (20x)") }
                                    Button("Pro 5x") { state.updateAccountPlan(acc, plan: "Google AI Pro (5x)") }
                                    Button("DevPro ($40)") { state.updateAccountPlan(acc, plan: "Google Developer Premium") }
                                    Button("Free") { state.updateAccountPlan(acc, plan: "Free") }
                                }
                                Button("✏️ 修改备注名...") { state.promptRenameAccount(acc) }
                                Button("🔄 清空登录态并换号重登") {
                                    state.syncAccountViaWeb(acc, forceInteractiveLogin: true, wipeSessionFirst: true)
                                }
                                Divider()
                                Button("🗑️ 删除此账号", role: .destructive) {
                                    state.confirmAndDeleteAccount(acc)
                                }
                            }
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
                Text("本机 agy CLI")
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
                Text("本机 CLI：\(state.colabLive?.email ?? "读取中...")")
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
            let hasSavedSession = AccountWebSyncController.hasSavedProfile(for: acc.id)
            let sharedBillingPeer = Parsers.findSharedBillingAccount(
                billingId: acc.billingAccountId,
                excludingId: acc.id,
                in: state.accounts
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(acc.email.isEmpty ? acc.alias : acc.email)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("\(acc.plan) · \(hasSavedSession ? "🔒 已记住登录(静默同步)" : "🔑 首次同步需登录一次")")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        state.syncAccountViaWeb(acc, forceInteractiveLogin: false, wipeSessionFirst: false)
                    } label: {
                        Label(webSync.isSyncing ? "同步中" : "自动同步", systemImage: "bolt.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(webSync.isSyncing)

                    Menu {
                        Menu("🏷️ 设置订阅档位") {
                            Button("Ultra20x") { state.updateAccountPlan(acc, plan: "Google AI Ultra (20x)") }
                            Button("Pro 5x") { state.updateAccountPlan(acc, plan: "Google AI Pro (5x)") }
                            Button("DevPro ($40)") { state.updateAccountPlan(acc, plan: "Google Developer Premium") }
                            Button("Free") { state.updateAccountPlan(acc, plan: "Free") }
                        }
                        Button("✏️ 修改备注名...") {
                            state.promptRenameAccount(acc)
                        }
                        Button("🔄 清空登录态并换号重登") {
                            state.syncAccountViaWeb(acc, forceInteractiveLogin: true, wipeSessionFirst: true)
                        }
                        Divider()
                        Button("🗑️ 删除此账号", role: .destructive) {
                            state.confirmAndDeleteAccount(acc)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                if let peer = sharedBillingPeer {
                    HStack(spacing: 6) {
                        Image(systemName: "link.circle.fill").foregroundStyle(.blue)
                        Text("与「\(peer.alias)」共用结算号 \(acc.billingAccountId)，菜单栏总额已自动去重")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                // Dual bucket headline: VPS vs Gemini API
                HStack(spacing: 8) {
                    miniKPI(title: "可用于 VPS", value: String(format: "%@%.0f", summary.primaryCurrency, summary.usdForVPS), badge: "VPS ✅", color: Color(red: 0.15, green: 0.39, blue: 0.92))
                    miniKPI(title: "可用于 Gemini API", value: String(format: "%@%.0f", summary.primaryCurrency, summary.usdForGeminiAPI), badge: "API ✅", color: Color(red: 0.02, green: 0.59, blue: 0.41))
                }

                if Parsers.shouldRecommendPerksSkill(for: acc) {
                    PerksPreludeCalloutView(
                        title: acc.lastWebSyncAt.isEmpty
                            ? "🎁 还没领 GCP $300 + $100 赠金？（前奏引导）"
                            : "🎁 当前账号 GCP 赠金为 $0 — 还没领取开发者权益？",
                        compact: false,
                        onCopyInstall: { state.copySkillInstallCommand() },
                        onCopyPrompt: { state.copySkillStarterPrompt() },
                        onOpenGuide: { state.openSkillGuideRepo() }
                    )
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

                ForEach(acc.credits) { c in
                    creditRowCard(c)
                }
            }
        } else {
            VStack(spacing: 10) {
                Text("还没有绑定 Google 账号")
                    .font(.system(size: 13, weight: .semibold))
                Text("在纯净系统浏览器独立窗口登录一次（无调试端口，支持 Passkey/两步验证），登完点「我已登录」即自动转后台静默刷新。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("⚡ 登录我的第一个 Google 账号") {
                    state.addNewAccountAndLogin()
                }
                .buttonStyle(.borderedProminent)

                Divider().padding(.vertical, 2)

                PerksPreludeCalloutView(
                    title: "🎁 还没领 $300 / $100 赠金或没开 VPS？",
                    compact: true,
                    onCopyInstall: { state.copySkillInstallCommand() },
                    onCopyPrompt: { state.copySkillStarterPrompt() },
                    onOpenGuide: { state.openSkillGuideRepo() }
                )
            }
            .frame(maxWidth: .infinity)
            .padding(16)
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
        let exp = Parsers.expiryBadgeText(days: days, kind: c.kind)
        let trimmedNote = c.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(c.kind.badgeTitle)
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(c.kind.tintColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(c.kind.tintColor)
                    .fixedSize()

                Text(c.label)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(exp.text)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(exp.level == "danger" || exp.level == "expired" ? .red : (exp.level == "warn" ? .orange : .secondary))
                    .fixedSize()
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(formattedAmount(c))
                    .font(.system(size: c.kind.unit == "FREE" ? 13.5 : 15, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                Spacer(minLength: 4)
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
                        .fixedSize()
                }
            }

            if c.kind.unit != "FREE" {
                ProgressView(value: c.fraction)
                    .tint(c.kind.tintColor)
            }

            Text("✅ \(c.kind.allowedSummary)")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if c.kind.unit == "FREE", !trimmedNote.isEmpty {
                Text("📌 \(trimmedNote)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let warning = c.kind.warningSummary {
                Text("❌ \(warning)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            } else if let tip = c.kind.tipSummary {
                Text("💡 \(tip)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        if let freeSpec = c.kind.freeSpecHeadline {
            return freeSpec
        }
        switch c.kind.unit {
        case "USD": return String(format: "%@%.2f / %@%.0f", c.currency, c.remaining, c.currency, c.total)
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

            Menu {
                Button("📋 复制一键安装命令 (Agy / Claude / Codex)") {
                    state.copySkillInstallCommand()
                }
                Button("💬 复制发给 Agent 的领取唤醒词") {
                    state.copySkillStarterPrompt()
                }
                Divider()
                Button("📖 打开 Milk Google（薅干谷歌）仓库 ↗") {
                    state.openSkillGuideRepo()
                }
            } label: {
                Label("薅干谷歌 Skill", systemImage: "gift")
                    .font(.system(size: 11.5))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("还没领满 $300 + $100 赠金？安装前奏技能「薅干谷歌 · Milk Google」让 AI 指导领齐")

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

// MARK: - Unclaimed Perks Prelude Callout Card

struct PerksPreludeCalloutView: View {
    let title: String
    let compact: Bool
    let onCopyInstall: () -> Void
    let onCopyPrompt: () -> Void
    let onOpenGuide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
                .foregroundStyle(.primary)
            Text("配套前奏技能「薅干谷歌 · Milk Google」支持 Antigravity / Claude Code / Codex 手把手带你领齐 $300 试用金、每月 $100/$40 赠金、Colab 算力并开通免密 VPS。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("📋 复制安装命令", action: onCopyInstall)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                Button("💬 复制唤醒词", action: onCopyPrompt)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Spacer()
                Button("📖 领取指南 ↗", action: onOpenGuide)
                    .buttonStyle(.borderless)
                    .font(.system(size: 10.5, weight: .medium))
            }
        }
        .padding(compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }
}

// MARK: - 2026 Eligibility Scope Matrix Window

struct ScopeMatrixWindowView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Agy Bar · Google AI / GCP 六大赠金与额度可用范围速查（2026 最新政策）")
                    .font(.title3.bold())
                Text("⚠️ 重点提醒：自 2026-11-16 起，新开通的 GCP $300 试用金仅可用于 VPS 等常规云服务，不再覆盖 Gemini API / Vertex AI；大模型付费调用请使用每月 $100/$40/$10 Ultra/Pro 赠金（每笔 12 个月有效）。")
                    .font(.callout)
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                PerksPreludeCalloutView(
                    title: "🧭 Step 1 前奏技能「薅干谷歌 · Milk Google」：还没领赠金或没配免密 VPS？",
                    compact: false,
                    onCopyInstall: { state.copySkillInstallCommand() },
                    onCopyPrompt: { state.copySkillStarterPrompt() },
                    onOpenGuide: { state.openSkillGuideRepo() }
                )

                if let toast = state.toastMessage {
                    Text(toast)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                }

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
                        if let freeSpec = kind.freeSpecHeadline {
                            Text("核心规格 / 额度：\(freeSpec)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(kind.tintColor)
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

// MARK: - Native Vector Agy Menu Bar & Header Branding

struct AgyArchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.08, y: h * 0.96))
        p.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.04),
            control1: CGPoint(x: w * 0.28, y: h * 0.68),
            control2: CGPoint(x: w * 0.36, y: h * 0.04)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.92, y: h * 0.96),
            control1: CGPoint(x: w * 0.64, y: h * 0.04),
            control2: CGPoint(x: w * 0.72, y: h * 0.68)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.72, y: h * 0.95),
            control1: CGPoint(x: w * 0.86, y: h * 0.99),
            control2: CGPoint(x: w * 0.77, y: h * 0.98)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.54),
            control1: CGPoint(x: w * 0.62, y: h * 0.70),
            control2: CGPoint(x: w * 0.56, y: h * 0.54)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.28, y: h * 0.95),
            control1: CGPoint(x: w * 0.44, y: h * 0.54),
            control2: CGPoint(x: w * 0.38, y: h * 0.70)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.08, y: h * 0.96),
            control1: CGPoint(x: w * 0.23, y: h * 0.98),
            control2: CGPoint(x: w * 0.14, y: h * 0.99)
        )
        p.closeSubpath()
        return p
    }
}

struct AgyBrandMarkView: View {
    var body: some View {
        VStack(spacing: 1.5) {
            AgyArchShape()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.20, green: 0.66, blue: 0.33),
                            Color(red: 0.98, green: 0.73, blue: 0.02),
                            Color(red: 0.92, green: 0.26, blue: 0.21),
                            Color(red: 0.26, green: 0.52, blue: 0.96)
                        ],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    )
                )
                .frame(width: 15, height: 12)
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.26, green: 0.52, blue: 0.96),
                            Color(red: 0.20, green: 0.66, blue: 0.33)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 14, height: 2.2)
        }
    }
}

enum AgyMenuBarIconRenderer {
    static func makeTemplateIcon(quotaFraction: Double?) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let arch = NSBezierPath()
            arch.move(to: NSPoint(x: 2.8, y: 12.2))
            arch.curve(
                to: NSPoint(x: 9.0, y: 1.6),
                controlPoint1: NSPoint(x: 5.5, y: 8.8),
                controlPoint2: NSPoint(x: 6.8, y: 1.6)
            )
            arch.curve(
                to: NSPoint(x: 15.2, y: 12.2),
                controlPoint1: NSPoint(x: 11.2, y: 1.6),
                controlPoint2: NSPoint(x: 12.5, y: 8.8)
            )
            arch.curve(
                to: NSPoint(x: 12.2, y: 12.0),
                controlPoint1: NSPoint(x: 14.3, y: 12.3),
                controlPoint2: NSPoint(x: 13.0, y: 12.2)
            )
            arch.curve(
                to: NSPoint(x: 9.0, y: 7.5),
                controlPoint1: NSPoint(x: 10.9, y: 9.2),
                controlPoint2: NSPoint(x: 9.9, y: 7.5)
            )
            arch.curve(
                to: NSPoint(x: 5.8, y: 12.0),
                controlPoint1: NSPoint(x: 8.1, y: 7.5),
                controlPoint2: NSPoint(x: 7.1, y: 9.2)
            )
            arch.curve(
                to: NSPoint(x: 2.8, y: 12.2),
                controlPoint1: NSPoint(x: 5.0, y: 12.2),
                controlPoint2: NSPoint(x: 3.7, y: 12.3)
            )
            arch.close()
            NSColor.black.setFill()
            arch.fill()

            let trackRect = NSRect(x: 2.2, y: 14.2, width: 13.6, height: 2.3)
            NSColor.black.withAlphaComponent(0.32).setFill()
            NSBezierPath(roundedRect: trackRect, xRadius: 1.15, yRadius: 1.15).fill()

            let clamped = min(1.0, max(0.08, quotaFraction ?? 1.0))
            let fillRect = NSRect(x: 2.2, y: 14.2, width: 13.6 * clamped, height: 2.3)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: fillRect, xRadius: 1.15, yRadius: 1.15).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
