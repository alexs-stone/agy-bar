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
    @Published var selectedSkin: AppSkin = AppSkin.loadSaved()
    @Published var appearanceMode: AppAppearanceMode = AppAppearanceMode.loadSaved()
    @Published var language: AppLanguage = AppLanguage.loadSaved()
    @Published var chimeEnabled: Bool = QuotaSoundPlayer.loadEnabled()
    @Published var resetCelebrationText: String?
    @Published var globalReset: GlobalResetSnapshot?
    @Published var isGlobalResetExpanded: Bool = false
    @Published var isSubmittingPrayer: Bool = false
    @Published var prayerPulseActive: Bool = false
    @Published var localPrayerCountThisRound: Int = 0
    @Published var storageError: String?

    let webSync: AccountWebSyncController
    private let store: AccountStore
    private let services: AppServices
    private let resetCache: GlobalResetCacheStore
    private var accountRequests: [UUID: UUID] = [:]
    private var resetRevision: UInt64 = 0
    private var prayerRequestID: UUID?
    private var pendingPrayerEventID: String?
    private var matrixWindow: NSWindow?
    private var pendingNewAccount: GoogleAccountRecord?
    private var pendingPrayerUUID: String?
    private(set) var isRefreshingGlobalReset: Bool = false
    private var resetRefreshPending = false
    private var pendingResetRefreshTriggersCLI = false

    init(
        store: AccountStore = AccountStore(directory: LocalStore.supportDir, legacyDirectory: LocalStore.legacySupportDir),
        services: AppServices = AppServices(),
        resetCache: GlobalResetCacheStore = .shared,
        webSync: AccountWebSyncController? = nil
    ) {
        self.store = store
        self.services = services
        self.resetCache = resetCache
        self.webSync = webSync ?? AccountWebSyncController(profilesDirectory: store.directory.appendingPathComponent("browser-profiles"))
        switch store.load() {
        case .loaded(let loaded):
            self.accounts = loaded
            self.selectedAccountId = loaded.first?.id
        case .missing: break
        case .failed(let error): self.storageError = error.localizedDescription
        }
        if let cached = resetCache.loadCachedSnapshot() {
            self.globalReset = cached
            let eid = cached.prayerEventId.isEmpty ? (cached.latestEvent?.id ?? "") : cached.prayerEventId
            self.localPrayerCountThisRound = resetCache.localPrayerCount(for: eid)
        }
    }

    private var canModifyAccounts: Bool { storageError == nil && store.isWritable }

    @discardableResult
    private func persistAccounts() -> Bool {
        guard canModifyAccounts else { return false }
        do {
            try store.save(accounts)
            return true
        } catch {
            storageError = error.localizedDescription
            accountRequests.removeAll()
            webSync.cancelActiveSync()
            return false
        }
    }

    func beginAccountRequest(_ id: UUID) -> UUID {
        let requestID = UUID()
        accountRequests[id] = requestID
        return requestID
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
            parts.append("GPU:\(colab.activeAssignments)")
        }
        return parts.isEmpty ? "Credits" : parts.joined(separator: " · ")
    }

    func selectSkin(_ skin: AppSkin) {
        withAnimation(.spring(response: 0.34, dampingFraction: 1.0)) {
            selectedSkin = skin
        }
        AppSkin.save(skin)
    }

    func selectAppearance(_ mode: AppAppearanceMode) {
        withAnimation(.easeInOut(duration: 0.2)) {
            appearanceMode = mode
        }
        AppAppearanceMode.save(mode)
        matrixWindow?.appearance = mode.nsAppearance
    }

    func cycleAppearance() {
        let next: AppAppearanceMode
        switch appearanceMode {
        case .system: next = .light
        case .light:  next = .dark
        case .dark:   next = .system
        }
        selectAppearance(next)
        showToast("\(L10n.tr(language, zh: "外观：", en: "Theme: "))\(next.title(language))")
    }

    func toggleLanguage() {
        let next = language.toggled
        withAnimation(.easeInOut(duration: 0.18)) {
            language = next
        }
        AppLanguage.save(next)
        matrixWindow?.title = L10n.tr(
            next,
            zh: "Agy Bar — 2026 赠金与额度范围速查",
            en: "Agy Bar — 2026 Credits & Quotas Scope Guide"
        )
    }

    func toggleChimeEnabled() {
        chimeEnabled.toggle()
        QuotaSoundPlayer.saveEnabled(chimeEnabled)
        if chimeEnabled {
            QuotaSoundPlayer.shared.playSystemGlass()
            showToast(L10n.tr(language, zh: "已开启满血提示音", en: "Reset sound enabled"))
        } else {
            showToast(L10n.tr(language, zh: "已静音满血提示音", en: "Reset sound muted"))
        }
    }

    func dismissResetCelebration() {
        withAnimation(.spring(response: 0.32, dampingFraction: 1.0)) {
            resetCelebrationText = nil
        }
    }

    private func triggerQuotaResetCelebration(bucketNames: [String]) {
        if chimeEnabled {
            QuotaSoundPlayer.shared.playSystemGlass()
        }
        let joined = bucketNames.joined(separator: " · ")
        let msg = L10n.tr(language, zh: "满血重置：\(joined)", en: "Quota Reset: \(joined)")
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            resetCelebrationText = msg
        }
        Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if self.resetCelebrationText == msg {
                withAnimation(.spring(response: 0.35, dampingFraction: 1.0)) {
                    self.resetCelebrationText = nil
                }
            }
        }
    }

    func refreshLocalCLIs() {
        refreshGlobalReset(triggerCLIRefreshOnNew: false)
        guard !isRefreshingCLI else { return }
        isRefreshingCLI = true
        let previousQuota = self.agyQuota
        Task {
            async let agy = services.quota()
            async let colab = services.colab()
            let (agyRes, colabRes) = await (agy, colab)

            let resets = Parsers.detectQuotaResets(previous: previousQuota, current: agyRes)
            withAnimation(.spring(response: 0.38, dampingFraction: 1.0)) {
                self.agyQuota = agyRes
                self.colabLive = colabRes
            }
            if !resets.isEmpty {
                self.triggerQuotaResetCelebration(bucketNames: resets)
            }

            if canModifyAccounts, let cu = colabRes.balanceCU, let email = colabRes.email {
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
                            label: "Colab CU",
                            remaining: cu,
                            total: cu,
                            expiresAt: "",
                            note: ""
                        ))
                    }
                    persistAccounts()
                }
            }
            self.isRefreshingCLI = false
        }
    }

    func refreshGlobalReset(triggerCLIRefreshOnNew: Bool = true) {
        guard !isRefreshingGlobalReset else {
            resetRefreshPending = true
            pendingResetRefreshTriggersCLI = pendingResetRefreshTriggersCLI || triggerCLIRefreshOnNew
            return
        }
        isRefreshingGlobalReset = true
        let requestRevision = resetRevision
        Task {
            defer {
                self.isRefreshingGlobalReset = false
                if self.resetRefreshPending {
                    let triggerCLI = self.pendingResetRefreshTriggersCLI
                    self.resetRefreshPending = false
                    self.pendingResetRefreshTriggersCLI = false
                    self.refreshGlobalReset(triggerCLIRefreshOnNew: triggerCLI)
                }
            }
            guard let snap = await services.reset() else { return }
            let incomingEvent = snap.prayerEventId.isEmpty ? (snap.latestEvent?.id ?? "") : snap.prayerEventId
            let currentEvent = globalReset.map { $0.prayerEventId.isEmpty ? ($0.latestEvent?.id ?? "") : $0.prayerEventId }
            if resetRevision != requestRevision, incomingEvent == currentEvent { return }

            let prevSeen = resetCache.loadLastSeenEvent()
            let newGlobalEvent = GlobalResetParser.detectNewGlobalReset(
                previousSeenEventId: prevSeen.id,
                previousSeenDate: prevSeen.date,
                current: snap
            )

            if let latest = snap.latestEvent {
                resetCache.saveLastSeenEvent(latest)
            }
            applyResetSnapshot(snap)

            if let event = newGlobalEvent {
                if self.chimeEnabled {
                    QuotaSoundPlayer.shared.playSystemGlass()
                }
                let badge = event.modelsBadge(self.language)
                let msg = L10n.tr(
                    self.language,
                    zh: "⚡ 官方全员重置 (@\(event.author))：\(badge)",
                    en: "⚡ Global Extra Reset (@\(event.author)): \(badge)"
                )
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    self.resetCelebrationText = msg
                }
                Task {
                    try? await Task.sleep(nanoseconds: 12_000_000_000)
                    if self.resetCelebrationText == msg {
                        withAnimation(.spring(response: 0.35, dampingFraction: 1.0)) {
                            self.resetCelebrationText = nil
                        }
                    }
                }
                if (triggerCLIRefreshOnNew || pendingResetRefreshTriggersCLI) && !self.isRefreshingCLI {
                    self.refreshLocalCLIs()
                }
            }
        }
    }

    func toggleGlobalResetExpanded() {
        if globalReset == nil {
            openGlobalResetTracker()
            return
        }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.92)) {
            isGlobalResetExpanded.toggle()
        }
    }

    func applyResetSnapshot(_ snapshot: GlobalResetSnapshot) {
        resetRevision &+= 1
        let eventID = snapshot.prayerEventId.isEmpty ? (snapshot.latestEvent?.id ?? "") : snapshot.prayerEventId
        if pendingPrayerEventID != eventID {
            pendingPrayerUUID = nil
            pendingPrayerEventID = nil
        }
        resetCache.saveCachedSnapshot(snapshot)
        globalReset = snapshot
        localPrayerCountThisRound = resetCache.localPrayerCount(for: eventID)
    }

    func submitGlobalPrayer() {
        guard !isSubmittingPrayer else { return }
        guard let snap = globalReset else {
            openGlobalResetTracker()
            return
        }
        let eventId = snap.prayerEventId.isEmpty ? (snap.latestEvent?.id ?? "") : snap.prayerEventId
        guard !eventId.isEmpty else {
            openGlobalResetTracker()
            return
        }

        let preClickCount = snap.prayerCount
        resetRevision &+= 1
        let revision = resetRevision
        let operationID = UUID()
        prayerRequestID = operationID
        withAnimation(.spring(response: 0.24, dampingFraction: 0.55)) {
            prayerPulseActive = true
            self.globalReset?.prayerCount = preClickCount + 1
        }
        Task {
            try? await Task.sleep(nanoseconds: 260_000_000)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                self.prayerPulseActive = false
            }
        }

        let reqId = pendingPrayerEventID == eventId ? (pendingPrayerUUID ?? UUID().uuidString.lowercased()) : UUID().uuidString.lowercased()
        pendingPrayerUUID = reqId
        pendingPrayerEventID = eventId
        isSubmittingPrayer = true

        Task {
            let outcome = await services.prayer(reqId, eventId)
            guard prayerRequestID == operationID else { return }
            self.isSubmittingPrayer = false
            prayerRequestID = nil
            let currentEventID = globalReset.map { $0.prayerEventId.isEmpty ? ($0.latestEvent?.id ?? "") : $0.prayerEventId }
            guard currentEventID == eventId else {
                pendingPrayerUUID = nil
                pendingPrayerEventID = nil
                refreshGlobalReset(triggerCLIRefreshOnNew: false)
                return
            }
            if resetRevision != revision {
                // A newer snapshot owns the global count, but acknowledgements still
                // own local bookkeeping and ambiguous failures retain the retry key.
                switch outcome {
                case .accepted:
                    pendingPrayerUUID = nil
                    pendingPrayerEventID = nil
                    localPrayerCountThisRound = resetCache.incrementLocalPrayerCount(for: eventId)
                case .dailyLimitReached, .newResetArrived:
                    pendingPrayerUUID = nil
                    pendingPrayerEventID = nil
                case .failed, .rateLimited: break
                }
                refreshGlobalReset(triggerCLIRefreshOnNew: false)
                return
            }

            switch outcome {
            case .accepted(let newCount, let countryCode, let topCountries):
                self.pendingPrayerUUID = nil
                pendingPrayerEventID = nil
                resetRevision &+= 1
                if var updated = self.globalReset {
                    updated.prayerCount = max(0, newCount)
                    if !topCountries.isEmpty {
                        updated.topCountries = topCountries
                    }
                    self.globalReset = updated
                    resetCache.saveCachedSnapshot(updated)
                }
                self.localPrayerCountThisRound = resetCache.incrementLocalPrayerCount(for: eventId)
                let flag = countryCode.map { GlobalResetParser.flagEmoji(forCountryCode: $0) } ?? ""
                let flagPart = flag.isEmpty ? "" : " \(flag)"
                let totalFormatted = NumberFormatter.localizedString(
                    from: NSNumber(value: self.globalReset?.prayerCount ?? newCount),
                    number: .decimal
                )
                self.showToast(L10n.tr(
                    self.language,
                    zh: "🙏 祈祷 +1（全球 \(totalFormatted)\(flagPart)）求 Varun 赐满血！",
                    en: "🙏 Prayer #\(totalFormatted)\(flagPart) sent — Manifesting reset!"
                ))

            case .dailyLimitReached(let currentCount):
                self.pendingPrayerUUID = nil
                pendingPrayerEventID = nil
                resetRevision &+= 1
                if var updated = self.globalReset {
                    updated.prayerCount = max(0, currentCount)
                    self.globalReset = updated
                    resetCache.saveCachedSnapshot(updated)
                }
                self.showToast(L10n.tr(
                    self.language,
                    zh: "今日祈祷次数已满，坐等全员回血 🙏",
                    en: "Daily prayer limit reached — hold tight! 🙏"
                ))

            case .newResetArrived:
                self.pendingPrayerUUID = nil
                pendingPrayerEventID = nil
                resetRevision &+= 1
                self.globalReset?.prayerCount = preClickCount
                self.showToast(L10n.tr(
                    self.language,
                    zh: "⚡ 新一轮全员重置到了！正在同步...",
                    en: "⚡ New global reset arrived! Syncing..."
                ))
                self.refreshGlobalReset(triggerCLIRefreshOnNew: true)

            case .rateLimited:
                resetRevision &+= 1
                self.globalReset?.prayerCount = preClickCount
                self.showToast(L10n.tr(
                    self.language,
                    zh: "手速太快啦，稍后再敲 🙏",
                    en: "Slow down a bit and try again 🙏"
                ))

            case .failed:
                resetRevision &+= 1
                self.globalReset?.prayerCount = preClickCount
                self.showToast(L10n.tr(
                    self.language,
                    zh: "祈祷通道繁忙，稍后再试 🙏",
                    en: "Tracker busy, please try again shortly"
                ))
            }
        }
    }

    func openGlobalResetTracker() {
        let urlStr = language == .zh ? "https://antigravityreset.com/zh-CN" : GlobalResetService.trackerHomeURL
        if let url = URL(string: urlStr) {
            NSWorkspace.shared.open(url)
        }
    }

    func openLatestResetPost() {
        if let urlStr = globalReset?.latestEvent?.sourceUrl, let url = URL(string: urlStr) {
            NSWorkspace.shared.open(url)
        } else {
            openGlobalResetTracker()
        }
    }

    func openSharePrayerOnX() {
        if let url = GlobalResetService.sharePrayerTweetURL() {
            NSWorkspace.shared.open(url)
        }
    }

    func addNewAccountAndLogin() {
        guard canModifyAccounts else { return }
        if let prevPending = pendingNewAccount {
            accountRequests[prevPending.id] = nil
            webSync.removeProfile(for: prevPending.id)
        }
        let draft = GoogleAccountRecord(
            id: UUID(),
            alias: L10n.tr(language, zh: "新账号 \(accounts.count + 1)", en: "Account \(accounts.count + 1)"),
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
        guard canModifyAccounts, accounts.contains(where: { $0.id == account.id }) || pendingNewAccount?.id == account.id else { return }
        let requestID = beginAccountRequest(account.id)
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
                guard let self, self.canModifyAccounts, self.accountRequests[account.id] == requestID else { return }
                if self.pendingNewAccount?.id == account.id {
                    self.pendingNewAccount = nil
                }
                if self.accounts.contains(where: { $0.id == account.id }) {
                    self.accounts.removeAll { $0.id == account.id }
                    guard self.persistAccounts() else { return }
                }
                self.selectedAccountId = existing.id
                self.accountRequests[account.id] = nil
                self.webSync.removeProfile(for: account.id)
                self.showToast(L10n.tr(self.language, zh: "已切回「\(existing.alias)」", en: "Switched to \(existing.alias)"))
            },
            onLoginCancelledForNewAccount: { [weak self] in
                guard let self, self.accountRequests[account.id] == requestID else { return }
                self.accountRequests[account.id] = nil
                if self.pendingNewAccount?.id == account.id {
                    let cancelId = account.id
                    self.pendingNewAccount = nil
                    self.webSync.removeProfile(for: cancelId)
                }
            },
            onComplete: { [weak self] result in
                self?.applyWebSyncResult(result, for: account, requestID: requestID)
            },
            onError: { [weak self] errMsg in
                guard let self, self.canModifyAccounts else { return }
                self.accountRequests[account.id] = nil
                if let index = self.accounts.firstIndex(where: { $0.id == account.id }) {
                    self.accounts[index].syncIssues = [errMsg]
                    self.persistAccounts()
                }
                self.showToast(errMsg)
            }
        )
    }

    func applyWebSyncResult(_ result: WebSyncResult, for account: GoogleAccountRecord, requestID: UUID) {
        guard canModifyAccounts, accountRequests[account.id] == requestID else { return }
        defer { accountRequests[account.id] = nil }
        let existingIndex = accounts.firstIndex(where: { $0.id == account.id })
        guard existingIndex != nil || pendingNewAccount?.id == account.id else { return }
        guard let email = try? SyncIdentity.verifiedEmail(result.detectedEmail, expected: account.email) else {
            showToast("Google identity could not be verified. No account data was changed.")
            return
        }
        guard Parsers.findDuplicateEmailAccount(email: email, excludingId: account.id, in: accounts) == nil else {
            showToast("This Google account is already connected.")
            return
        }
        var updated = existingIndex.map { accounts[$0] } ?? pendingNewAccount!
        updated.email = email
        if let plan = result.detectedPlan, !plan.isEmpty { updated.plan = plan }
        if AccountLabelFormatter.isAutoGeneratedAlias(updated.alias, email: email) {
            updated.alias = AccountLabelFormatter.defaultShortAlias(email: email, plan: updated.plan, fallback: updated.alias)
        }
        var issues: [String] = []
        var verifiedGCP = false
        switch result.gcp {
        case .success(let credits):
            if credits.isEmpty {
                issues.append("GCP: Empty response was not confirmed")
            } else {
                verifiedGCP = true
                updated.credits.removeAll { $0.kind == .gcpFreeTrial || $0.kind == .gdpMonthlyCredit || $0.kind == .gcpOtherCredit }
                updated.credits.insert(contentsOf: credits, at: 0)
            }
        case .confirmedEmpty:
            verifiedGCP = true
            updated.credits.removeAll { $0.kind == .gcpFreeTrial || $0.kind == .gdpMonthlyCredit || $0.kind == .gcpOtherCredit }
        case .failed(let reason): issues.append("GCP: \(reason)")
        }
        if verifiedGCP {
            if let bid = result.detectedBillingId, !bid.isEmpty { updated.billingAccountId = bid }
            if let upgraded = result.detectedTrialUpgraded { updated.trialUpgraded = upgraded }
        }
        if let required = result.benefitsActionRequired { updated.monthlyBenefitActionRequired = required }
        if let issue = result.benefitsIssue { issues.append("Benefits: \(issue)") }
        let flow: (remaining: Double, resetDate: String)?
        switch result.flow {
        case .success(let value): flow = value
        case .confirmedEmpty: flow = (0, "")
        case .failed(let reason):
            flow = nil
            issues.append("Flow: \(reason)")
        }
        if let flow {
            if let index = updated.credits.firstIndex(where: { $0.kind == .aiCredits }) {
                updated.credits[index].remaining = flow.remaining
                updated.credits[index].total = max(updated.credits[index].total, flow.remaining)
                updated.credits[index].expiresAt = flow.resetDate
            } else {
                updated.credits.append(CreditBucket(id: "flow-live-\(account.id)", kind: .aiCredits,
                    label: "Google Flow Credits", remaining: flow.remaining, total: max(1, flow.remaining), expiresAt: flow.resetDate, note: ""))
            }
        }
        updated.syncIssues = issues
        if issues.isEmpty {
            let df = DateFormatter()
            df.dateFormat = "MM-dd HH:mm"
            updated.lastWebSyncAt = df.string(from: Date())
        }
        if let existingIndex { accounts[existingIndex] = updated }
        else {
            accounts.append(updated)
            pendingNewAccount = nil
            selectedAccountId = updated.id
        }
        guard persistAccounts() else { return }
        showToast(issues.isEmpty ? result.summaryMessage : "Partial sync. Unread sources retain their previous balances.")
        refreshLocalCLIs()
    }

    func updateAccountPlan(_ acc: GoogleAccountRecord, plan: String) {
        guard canModifyAccounts else { return }
        guard let idx = accounts.firstIndex(where: { $0.id == acc.id }) else { return }
        accounts[idx].plan = plan
        accounts[idx].alias = AccountLabelFormatter.defaultShortAlias(
            email: accounts[idx].email,
            plan: plan,
            fallback: accounts[idx].alias
        )
        guard persistAccounts() else { return }
        showToast("\(L10n.tr(language, zh: "已切换：", en: "Plan: "))\(accounts[idx].alias)")
    }

    func promptRenameAccount(_ acc: GoogleAccountRecord) {
        guard canModifyAccounts else { return }
        let alert = NSAlert()
        alert.messageText = L10n.tr(language, zh: "修改备注名", en: "Rename Account")
        alert.informativeText = acc.email.isEmpty ? "" : acc.email
        alert.addButton(withTitle: L10n.tr(language, zh: "保存", en: "Save"))
        alert.addButton(withTitle: L10n.tr(language, zh: "取消", en: "Cancel"))

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = acc.alias
        alert.accessoryView = input
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let trimmed = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if canModifyAccounts, !trimmed.isEmpty, let idx = accounts.firstIndex(where: { $0.id == acc.id }) {
                accounts[idx].alias = trimmed
                persistAccounts()
            }
        }
    }

    func confirmAndDeleteAccount(_ acc: GoogleAccountRecord) {
        guard canModifyAccounts else { return }
        if acc.isEmptyGhost {
            deleteAccount(acc.id)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr(language, zh: "删除「\(acc.alias)」？", en: "Remove \"\(acc.alias)\"?")
        alert.informativeText = L10n.tr(
            language,
            zh: "将移除本地记录并清理该账号的独立浏览器目录。",
            en: "Removes this account and cleans its isolated browser profile."
        )
        alert.addButton(withTitle: L10n.tr(language, zh: "删除", en: "Remove"))
        alert.addButton(withTitle: L10n.tr(language, zh: "取消", en: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            deleteAccount(acc.id)
            showToast(L10n.tr(language, zh: "已删除「\(acc.alias)」", en: "Removed \(acc.alias)"))
        }
    }

    func deleteAccount(_ id: UUID) {
        guard canModifyAccounts else { return }
        accountRequests[id] = nil
        webSync.cancelSync(for: id)
        accounts.removeAll { $0.id == id }
        if selectedAccountId == id {
            selectedAccountId = accounts.first?.id
        }
        guard persistAccounts() else { return }
        webSync.removeProfile(for: id)
    }

    func showScopeMatrixWindow() {
        if let existing = matrixWindow {
            existing.appearance = appearanceMode.nsAppearance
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
        win.title = L10n.tr(
            language,
            zh: "Agy Bar — 2026 赠金与额度范围速查",
            en: "Agy Bar — 2026 Credits & Quotas Scope Guide"
        )
        win.appearance = appearanceMode.nsAppearance
        win.contentView = NSHostingView(rootView: ScopeMatrixWindowView(state: self))
        win.center()
        win.isReleasedWhenClosed = false
        self.matrixWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func showToast(_ msg: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 1.0)) {
            toastMessage = msg
        }
        Task {
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            if toastMessage == msg {
                withAnimation(.spring(response: 0.32, dampingFraction: 1.0)) {
                    toastMessage = nil
                }
            }
        }
    }

    func copySkillInstallCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CompanionSkillConfig.installCommand, forType: .string)
        showToast(L10n.tr(language, zh: "已复制 Skill 安装命令", en: "Copied skill install command"))
    }

    func copySkillStarterPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CompanionSkillConfig.agentStarterPrompt, forType: .string)
        showToast(L10n.tr(language, zh: "已复制唤醒词", en: "Copied agent prompt"))
    }

    func openSkillGuideRepo() {
        if let url = URL(string: CompanionSkillConfig.skillRepoURL) {
            NSWorkspace.shared.open(url)
        }
    }

    func copyText(_ value: String, toast: String) {
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        showToast(toast)
    }

    func promptAddOrEditWorkload(for acc: GoogleAccountRecord, existing: WorkloadItem? = nil) {
        guard canModifyAccounts else { return }
        guard accounts.contains(where: { $0.id == acc.id }) else { return }

        let alert = NSAlert()
        alert.messageText = existing == nil
            ? L10n.tr(language, zh: "添加 VPS 实例", en: "Add VPS Instance")
            : L10n.tr(language, zh: "编辑 VPS 实例", en: "Edit VPS Instance")
        alert.informativeText = L10n.tr(
            language,
            zh: "用于展示硬件规格、一键复制 SSH 以及推算赠金续航。",
            en: "Displays hardware specs, 1-click SSH copy, and credit runway."
        )
        alert.addButton(withTitle: L10n.tr(language, zh: "保存", en: "Save"))
        alert.addButton(withTitle: L10n.tr(language, zh: "取消", en: "Cancel"))

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 176)

        func makeField(placeholder: String, value: String) -> NSTextField {
            let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            tf.placeholderString = placeholder
            tf.stringValue = value
            return tf
        }

        let nameField = makeField(placeholder: "tokyo-vps / us-free", value: existing?.cleanDisplayName ?? "")
        let specField = makeField(placeholder: "e2-medium · 2C / 4G / 30G 标准盘", value: existing?.resolvedSpecHeadline ?? "e2-medium · 2C / 4G / 30G 标准盘")
        let regionField = makeField(placeholder: "asia-northeast1-b / us-west1-b", value: existing?.region ?? "asia-northeast1-b")
        let ipField = makeField(placeholder: "IP (203.0.113.10)", value: existing?.externalIP ?? "")
        let sshField = makeField(placeholder: "SSH (ssh tokyo-vps)", value: existing?.sshCommand ?? "")
        let costField = makeField(placeholder: "USD/mo (32.94 or 0)", value: existing.map { String(format: "%.2f", $0.monthlyCostUSD) } ?? "32.94")

        for tf in [nameField, specField, regionField, ipField, sshField, costField] {
            stack.addArrangedSubview(tf)
        }
        alert.accessoryView = stack
        NSApp.activate(ignoringOtherApps: true)

        if alert.runModal() == .alertFirstButtonReturn {
            let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard canModifyAccounts, !name.isEmpty,
                  let accIdx = accounts.firstIndex(where: { $0.id == acc.id }) else { return }
            let cost = Double(costField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
            let item = WorkloadItem(
                id: existing?.id ?? "wl-\(UUID().uuidString.prefix(8))",
                name: name,
                region: regionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                externalIP: ipField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                monthlyCostUSD: max(0.0, cost),
                machineSpec: specField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                sshCommand: sshField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                note: existing?.note ?? ""
            )
            if let existing = existing,
               let wIdx = accounts[accIdx].workloads.firstIndex(where: { $0.id == existing.id }) {
                accounts[accIdx].workloads[wIdx] = item
            } else {
                accounts[accIdx].workloads.append(item)
            }
            guard persistAccounts() else { return }
            showToast("\(L10n.tr(language, zh: "已保存：", en: "Saved: "))\(item.cleanDisplayName)")
        }
    }

    func removeWorkload(_ workloadId: String, from acc: GoogleAccountRecord) {
        guard canModifyAccounts else { return }
        guard let accIdx = accounts.firstIndex(where: { $0.id == acc.id }) else { return }
        accounts[accIdx].workloads.removeAll { $0.id == workloadId }
        guard persistAccounts() else { return }
        showToast(L10n.tr(language, zh: "已移除 VPS", en: "Removed VPS"))
    }
}

// MARK: - Main Popover Shell (3 Live Skins + Instant Light/Dark + ZH/EN)

struct MenuBarPopoverView: View {
    @ObservedObject var state: AppState
    @ObservedObject var webSync: AccountWebSyncController

    var body: some View {
        Group {
            if let forced = state.appearanceMode.swiftUIColorScheme {
                MenuBarPopoverInnerView(state: state, webSync: webSync)
                    .environment(\.colorScheme, forced)
            } else {
                MenuBarPopoverInnerView(state: state, webSync: webSync)
            }
        }
    }
}

private struct MenuBarPopoverInnerView: View {
    @ObservedObject var state: AppState
    @ObservedObject var webSync: AccountWebSyncController
    @Environment(\.colorScheme) var colorScheme

    private var lang: AppLanguage { state.language }

    var body: some View {
        VStack(spacing: 0) {
            if state.selectedSkin == .editorial {
                editorialHeaderBar
            } else {
                compactSegmentedHeaderBar
            }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.75)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    statusBanners

                    switch state.selectedSkin {
                    case .rings:
                        RingsSkinBodyView(state: state, webSync: webSync)
                    case .editorial:
                        EditorialSkinBodyView(state: state, webSync: webSync)
                    case .cockpit:
                        CockpitSkinBodyView(state: state, webSync: webSync)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, state.selectedSkin == .editorial ? 4 : 11)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.75)

            footerBar
        }
        .frame(width: 428, height: 690)
        .background(popoverBackground)
        .onAppear {
            if state.agyQuota == nil {
                state.refreshLocalCLIs()
            }
        }
    }

    @ViewBuilder
    private var popoverBackground: some View {
        switch state.selectedSkin {
        case .editorial:
            AgyPalette.editorialBg(colorScheme)
        case .cockpit:
            colorScheme == .dark
                ? Color(red: 0.068, green: 0.078, blue: 0.102)
                : Color(red: 0.965, green: 0.970, blue: 0.980)
        case .rings:
            colorScheme == .dark
                ? Color(red: 0.095, green: 0.098, blue: 0.110)
                : Color(red: 0.962, green: 0.965, blue: 0.974)
        }
    }

    private var compactSegmentedHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                AgyBrandMarkView()
                Text("Agy Bar")
                    .font(.system(size: 13.5, weight: .semibold))
                    .tracking(-0.2)
            }
            .fixedSize()

            Spacer(minLength: 4)

            if !state.accounts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(state.accounts) { acc in
                            let selected = state.selectedAccount?.id == acc.id
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 1.0)) {
                                    state.selectedAccountId = acc.id
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(acc.monthlyBenefitActionRequired ? AgyPalette.amber : AgyPalette.emerald)
                                        .frame(width: 5.5, height: 5.5)
                                    Text(acc.pillLabel)
                                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(selected ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white) : Color.clear)
                                        .shadow(color: selected ? Color.black.opacity(0.08) : .clear, radius: 1.5, x: 0, y: 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                AccountOptionsMenuContent(state: state, acc: acc)
                            }
                        }
                    }
                    .padding(2.5)
                    .background(Color.primary.opacity(0.06), in: Capsule(style: .continuous))
                }
                .frame(maxWidth: 224)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button {
                    state.refreshLocalCLIs()
                } label: {
                    Group {
                        if state.isRefreshingCLI {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr(lang, zh: "刷新配额", en: "Refresh Quotas"))

                Button {
                    state.addNewAccountAndLogin()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(webSync.isSyncing)
                .help(L10n.tr(lang, zh: "添加账号", en: "Add Account"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            colorScheme == .dark
                ? Color(red: 0.11, green: 0.118, blue: 0.142)
                : Color.white.opacity(0.88)
        )
    }

    private var editorialHeaderBar: some View {
        let teal = AgyPalette.editorialTeal(colorScheme)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    AgyArchShape()
                        .fill(Color.primary)
                        .frame(width: 14, height: 11)
                    Text("Agy Bar")
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(-0.2)
                }

                Spacer()

                Button {
                    state.refreshLocalCLIs()
                } label: {
                    if state.isRefreshingCLI {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)
                .help(L10n.tr(lang, zh: "刷新配额", en: "Refresh Quotas"))

                Button {
                    state.addNewAccountAndLogin()
                } label: {
                    Text(L10n.tr(lang, zh: "+ 账号", en: "+ Account"))
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .disabled(webSync.isSyncing)
            }

            if !state.accounts.isEmpty {
                HStack(spacing: 14) {
                    ForEach(state.accounts) { acc in
                        let selected = state.selectedAccount?.id == acc.id
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 1.0)) {
                                state.selectedAccountId = acc.id
                            }
                        } label: {
                            HStack(spacing: 4.5) {
                                Circle()
                                    .fill(selected ? teal : Color.primary.opacity(0.24))
                                    .frame(width: 5, height: 5)
                                Text(acc.pillLabel)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            AccountOptionsMenuContent(state: state, acc: acc)
                        }
                    }

                    Spacer()

                    if let bid = state.selectedAccount?.billingAccountId, !bid.isEmpty {
                        Text("···\(String(bid.suffix(6)))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AgyPalette.editorialBg(colorScheme))
    }

    @ViewBuilder
    private var statusBanners: some View {
        if let error = state.storageError {
            Label(L10n.tr(lang, zh: "账号存储异常，已暂停写入：", en: "Account storage is read-only: ") + error,
                  systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11)).foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let issues = state.selectedAccount?.syncIssues, !issues.isEmpty {
            Label(L10n.tr(lang, zh: "部分来源未更新，余额可能已过时：", en: "Some balances may be stale: ") + issues.joined(separator: " · "),
                  systemImage: "exclamationmark.triangle")
                .font(.system(size: 11)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let celebration = state.resetCelebrationText {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AgyPalette.emerald)
                Text(celebration)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button {
                    state.dismissResetCelebration()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AgyPalette.emerald.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AgyPalette.emerald.opacity(0.32), lineWidth: 0.75))
        }

        if webSync.isSyncing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(webSync.statusText)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(2)
                Spacer()
                Button(L10n.tr(lang, zh: "取消", en: "Cancel")) {
                    webSync.cancelActiveSync()
                }
                .controlSize(.mini)
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.75))
        } else if let toast = state.toastMessage {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(toast)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.75))
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Button {
                state.showScopeMatrixWindow()
            } label: {
                Label(L10n.tr(lang, zh: "范围速查", en: "Scope Guide"), systemImage: "tablecells")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderless)

            Menu {
                Button {
                    state.copySkillInstallCommand()
                } label: {
                    Label(L10n.tr(lang, zh: "复制安装命令", en: "Copy Install Command"), systemImage: "terminal")
                }
                Button {
                    state.copySkillStarterPrompt()
                } label: {
                    Label(L10n.tr(lang, zh: "复制唤醒词", en: "Copy Agent Prompt"), systemImage: "text.bubble")
                }
                Divider()
                Button {
                    state.openSkillGuideRepo()
                } label: {
                    Label(L10n.tr(lang, zh: "打开 GitHub", en: "Open GitHub"), systemImage: "arrow.up.right.square")
                }
            } label: {
                Label(L10n.tr(lang, zh: "薅干谷歌", en: "Milk Google"), systemImage: "sparkles")
                    .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            if let acc = state.selectedAccount, !acc.billingAccountId.isEmpty {
                Button {
                    if let url = URL(string: "https://console.cloud.google.com/billing/\(acc.billingAccountId)/credits/all") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(L10n.tr(lang, zh: "账单", en: "Billing"))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
            }

            Button(L10n.tr(lang, zh: "退出", en: "Quit")) {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .background(
            state.selectedSkin == .editorial
                ? AgyPalette.editorialBg(colorScheme)
                : (colorScheme == .dark
                    ? Color(red: 0.11, green: 0.118, blue: 0.142)
                    : Color.white.opacity(0.88))
        )
    }
}

// MARK: - Unclaimed Perks Prelude Callout Card (Bilingual & Concise)

struct PerksPreludeCalloutView: View {
    let lang: AppLanguage
    let compact: Bool
    let onCopyInstall: () -> Void
    let onCopyPrompt: () -> Void
    let onOpenGuide: () -> Void

    private let accent = Color(red: 0.45, green: 0.25, blue: 0.92)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "gift.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text(L10n.tr(lang, zh: "还没领 $300 + $100 开发者赠金？", en: "Unclaimed $300 + $100 Google Perks?"))
                    .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            Text(L10n.tr(
                lang,
                zh: "安装「Milk Google · 薅干谷歌」Skill，让 Agy / Claude / Codex 带你领齐赠金与免密 VPS。",
                en: "Install Milk Google skill so Agy / Claude / Codex guides you through claiming credits & VPS."
            ))
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Button(action: onCopyInstall) {
                    Label(L10n.tr(lang, zh: "安装命令", en: "Install Cmd"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.mini)

                Button(action: onCopyPrompt) {
                    Label(L10n.tr(lang, zh: "唤醒词", en: "Prompt"), systemImage: "text.bubble")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Spacer()

                Button(action: onOpenGuide) {
                    HStack(spacing: 2) {
                        Text("GitHub")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(compact ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.22), lineWidth: 0.75))
    }
}

// MARK: - 2026 Eligibility Scope Matrix Window (Bilingual)

struct ScopeMatrixWindowView: View {
    @ObservedObject var state: AppState

    var body: some View {
        let lang = state.language
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.tr(
                    lang,
                    zh: "Agy Bar · Google AI / GCP 六大赠金与额度范围速查（2026）",
                    en: "Agy Bar · Google AI & GCP 2026 Perks Eligibility Scope Guide"
                ))
                .font(.system(size: 17, weight: .semibold))
                .tracking(-0.2)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AgyPalette.amber)
                    Text(L10n.tr(
                        lang,
                        zh: "自 2026-11-16 起，GCP $300 新户试用金仅限 VPS 等常规云基建，不再覆盖 Gemini API / Vertex AI；付费大模型请使用每月 $100/$40/$10 开发者赠金。",
                        en: "Since Nov 16, 2026, the GCP $300 Free Trial covers infra/VPS only and excludes Gemini API & Vertex AI. Use monthly $100/$40/$10 Developer Credits for paid Gemini models."
                    ))
                    .font(.system(size: 12.5))
                    .lineSpacing(2)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AgyPalette.amber.opacity(0.11)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AgyPalette.amber.opacity(0.26), lineWidth: 0.75))

                PerksPreludeCalloutView(
                    lang: lang,
                    compact: false,
                    onCopyInstall: { state.copySkillInstallCommand() },
                    onCopyPrompt: { state.copySkillStarterPrompt() },
                    onOpenGuide: { state.openSkillGuideRepo() }
                )

                ForEach(CreditKind.allCases) { kind in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Image(systemName: kind.symbolName)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(kind.badgeTitle(lang))
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(kind.tintColor.opacity(0.14), in: Capsule(style: .continuous))
                            .foregroundStyle(kind.tintColor)

                            Text(kind.displayName(lang)).font(.system(size: 13.5, weight: .semibold))
                            Spacer()

                            if kind.showsMonetaryScopePills {
                                HStack(spacing: 6) {
                                    ScopeBadgePill(label: "VPS", allowed: kind.coversVPS)
                                    ScopeBadgePill(label: "Gemini API", allowed: kind.coversGeminiAPI)
                                }
                            } else {
                                Text(kind.cleanRoleTag(lang))
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(kind.tintColor.opacity(0.12), in: Capsule(style: .continuous))
                                    .foregroundStyle(kind.tintColor)
                            }
                        }

                        if let freeSpec = kind.freeSpecHeadline(lang) {
                            Text(freeSpec)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(kind.tintColor)
                        }

                        Text(kind.validitySummary(lang))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        SpecLineRow(symbol: "checkmark.circle.fill", tint: AgyPalette.emerald, text: kind.allowedSummary(lang), textColor: .primary)

                        if let warning = kind.warningSummary(lang) {
                            SpecLineRow(symbol: "exclamationmark.triangle.fill", tint: AgyPalette.coral, text: warning, textColor: AgyPalette.coral)
                        }
                        if let tip = kind.tipSummary(lang) {
                            SpecLineRow(symbol: "lightbulb.fill", tint: AgyPalette.amber, text: tip)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                }
            }
            .padding(18)
        }
    }
}

// MARK: - Native Vector Brand Mark & Skin-Adaptive macOS Menu Bar Template Icons

struct AgyArchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.08, y: h * 0.96))
        p.addCurve(to: CGPoint(x: w * 0.50, y: h * 0.04), control1: CGPoint(x: w * 0.28, y: h * 0.68), control2: CGPoint(x: w * 0.36, y: h * 0.04))
        p.addCurve(to: CGPoint(x: w * 0.92, y: h * 0.96), control1: CGPoint(x: w * 0.64, y: h * 0.04), control2: CGPoint(x: w * 0.72, y: h * 0.68))
        p.addCurve(to: CGPoint(x: w * 0.72, y: h * 0.95), control1: CGPoint(x: w * 0.86, y: h * 0.99), control2: CGPoint(x: w * 0.77, y: h * 0.98))
        p.addCurve(to: CGPoint(x: w * 0.50, y: h * 0.54), control1: CGPoint(x: w * 0.62, y: h * 0.70), control2: CGPoint(x: w * 0.56, y: h * 0.54))
        p.addCurve(to: CGPoint(x: w * 0.28, y: h * 0.95), control1: CGPoint(x: w * 0.44, y: h * 0.54), control2: CGPoint(x: w * 0.38, y: h * 0.70))
        p.addCurve(to: CGPoint(x: w * 0.08, y: h * 0.96), control1: CGPoint(x: w * 0.23, y: h * 0.98), control2: CGPoint(x: w * 0.14, y: h * 0.99))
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
                        colors: [Color(red: 0.26, green: 0.52, blue: 0.96), Color(red: 0.20, green: 0.66, blue: 0.33)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 14, height: 2.2)
        }
    }
}

enum AgyMenuBarIconRenderer {
    static func makeTemplateIcon(
        skin: AppSkin = .rings,
        quota5h: Double? = nil,
        quotaWeekly: Double? = nil
    ) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let f5 = min(1.0, max(0.08, quota5h ?? quotaWeekly ?? 0.95))
        let fw = min(1.0, max(0.08, quotaWeekly ?? quota5h ?? 0.99))

        let image = NSImage(size: size, flipped: false) { _ in
            switch skin {
            case .rings:
                let center = NSPoint(x: 9.0, y: 9.0)
                let outerR: CGFloat = 7.0
                let innerR: CGFloat = 4.0

                let outerTrack = NSBezierPath()
                outerTrack.appendArc(withCenter: center, radius: outerR, startAngle: 0, endAngle: 360)
                outerTrack.lineWidth = 2.05
                NSColor.black.withAlphaComponent(0.24).setStroke()
                outerTrack.stroke()

                let innerTrack = NSBezierPath()
                innerTrack.appendArc(withCenter: center, radius: innerR, startAngle: 0, endAngle: 360)
                innerTrack.lineWidth = 1.8
                NSColor.black.withAlphaComponent(0.24).setStroke()
                innerTrack.stroke()

                let outerArc = NSBezierPath()
                outerArc.appendArc(withCenter: center, radius: outerR, startAngle: 90, endAngle: 90 - CGFloat(f5 * 350.0), clockwise: true)
                outerArc.lineWidth = 2.05
                outerArc.lineCapStyle = .round
                NSColor.black.setStroke()
                outerArc.stroke()

                let innerArc = NSBezierPath()
                innerArc.appendArc(withCenter: center, radius: innerR, startAngle: 90, endAngle: 90 - CGFloat(fw * 350.0), clockwise: true)
                innerArc.lineWidth = 1.8
                innerArc.lineCapStyle = .round
                NSColor.black.setStroke()
                innerArc.stroke()

                let dot = NSBezierPath(ovalIn: NSRect(x: 8.1, y: 8.1, width: 1.8, height: 1.8))
                NSColor.black.setFill()
                dot.fill()

            case .editorial:
                let center = NSPoint(x: 9.0, y: 8.8)
                let r: CGFloat = 7.2
                let startDeg: CGFloat = 210
                let endFullDeg: CGFloat = -30

                let track = NSBezierPath()
                track.appendArc(withCenter: center, radius: r, startAngle: startDeg, endAngle: endFullDeg, clockwise: true)
                track.lineWidth = 1.45
                track.lineCapStyle = .round
                NSColor.black.withAlphaComponent(0.26).setStroke()
                track.stroke()

                let valArc = NSBezierPath()
                valArc.appendArc(withCenter: center, radius: r, startAngle: startDeg, endAngle: startDeg - CGFloat(f5 * 240.0), clockwise: true)
                valArc.lineWidth = 1.6
                valArc.lineCapStyle = .round
                NSColor.black.setStroke()
                valArc.stroke()

                let letterA = NSBezierPath()
                letterA.move(to: NSPoint(x: 6.1, y: 5.2))
                letterA.line(to: NSPoint(x: 9.0, y: 12.2))
                letterA.line(to: NSPoint(x: 11.9, y: 5.2))
                letterA.move(to: NSPoint(x: 7.2, y: 7.5))
                letterA.line(to: NSPoint(x: 10.8, y: 7.5))
                letterA.lineWidth = 1.45
                letterA.lineCapStyle = .round
                letterA.lineJoinStyle = .round
                NSColor.black.setStroke()
                letterA.stroke()

            case .cockpit:
                let arch = NSBezierPath()
                arch.move(to: NSPoint(x: 2.8, y: 5.8))
                arch.curve(to: NSPoint(x: 9.0, y: 16.4), controlPoint1: NSPoint(x: 5.5, y: 9.2), controlPoint2: NSPoint(x: 6.8, y: 16.4))
                arch.curve(to: NSPoint(x: 15.2, y: 5.8), controlPoint1: NSPoint(x: 11.2, y: 16.4), controlPoint2: NSPoint(x: 12.5, y: 9.2))
                arch.curve(to: NSPoint(x: 12.2, y: 6.0), controlPoint1: NSPoint(x: 14.3, y: 5.7), controlPoint2: NSPoint(x: 13.0, y: 5.8))
                arch.curve(to: NSPoint(x: 9.0, y: 10.5), controlPoint1: NSPoint(x: 10.9, y: 8.8), controlPoint2: NSPoint(x: 9.9, y: 10.5))
                arch.curve(to: NSPoint(x: 5.8, y: 6.0), controlPoint1: NSPoint(x: 8.1, y: 10.5), controlPoint2: NSPoint(x: 7.1, y: 8.8))
                arch.curve(to: NSPoint(x: 2.8, y: 5.8), controlPoint1: NSPoint(x: 5.0, y: 5.8), controlPoint2: NSPoint(x: 3.7, y: 5.7))
                arch.close()
                NSColor.black.setFill()
                arch.fill()

                let trackRect = NSRect(x: 2.2, y: 1.5, width: 13.6, height: 2.3)
                NSColor.black.withAlphaComponent(0.30).setFill()
                NSBezierPath(roundedRect: trackRect, xRadius: 1.15, yRadius: 1.15).fill()

                let fillRect = NSRect(x: 2.2, y: 1.5, width: 13.6 * fw, height: 2.3)
                NSColor.black.setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: 1.15, yRadius: 1.15).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
