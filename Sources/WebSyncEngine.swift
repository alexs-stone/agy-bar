import AppKit
import Darwin
import Foundation
import SwiftUI

struct WebSyncResult {
    var detectedEmail: String?
    var detectedBillingId: String?
    var detectedPlan: String?
    var detectedTrialUpgraded: Bool?
    var gcpCredits: [CreditBucket]
    var benefitsActionRequired: Bool?
    var flowCredits: (remaining: Double, resetDate: String)?
    var summaryMessage: String
}

enum BrowserEngineError: LocalizedError {
    case noChromiumBrowserInstalled
    case launchFailed(String)
    case cdpPortTimeout
    case loginCancelledByUser
    case loginTimedOut
    case sessionNeedsInteractiveLogin
    case cdpTimeout(String)

    var errorDescription: String? {
        switch self {
        case .noChromiumBrowserInstalled:
            return "未检测到 Chrome / Brave / Edge / Arc 浏览器，请安装任一主流 Chromium 内核浏览器以完成 Google 安全登录。"
        case .launchFailed(let msg):
            return "启动独立浏览器隔离盒失败：\(msg)"
        case .cdpPortTimeout:
            return "等待浏览器调试通道超时，请重试。"
        case .loginCancelledByUser:
            return "已取消登录（窗口已关闭）"
        case .loginTimedOut:
            return "等待 Google 登录超时（5 分钟），请重试。"
        case .sessionNeedsInteractiveLogin:
            return "需要首次登录 Google"
        case .cdpTimeout(let step):
            return "页面通讯超时（\(step)）"
        }
    }
}

@MainActor
private final class LoginGuidePanelController {
    private var panel: NSPanel?

    func show(browserName: String, onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        close()

        let view = LoginGuideHUDView(
            browserName: browserName,
            onConfirm: onConfirm,
            onCancel: onCancel
        )
        let hosting = NSHostingView(rootView: view)

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 156),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        p.title = "Agy Bar — 安全登录引导"
        p.level = .floating
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.maxX - 380 - 20
            let y = vf.maxY - 156 - 20
            p.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            p.center()
        }

        p.orderFrontRegardless()
        self.panel = p
    }

    func close() {
        panel?.close()
        panel = nil
    }
}

private struct LoginGuideHUDView: View {
    let browserName: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("请在打开的 \(browserName) 纯净窗口完成 Google 登录（无调试端口，支持 Passkey/两步验证）。登录看到 Google Cloud 页面后，点下方按钮立即同步。")
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Button("✅ 我已登录，关闭窗口并同步") {
                    onConfirm()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 380, height: 156)
    }
}

/// Drives a genuine system Chromium browser (Chrome / Brave / Edge / Arc) using a per-account
/// isolated `--user-data-dir` inside `~/Library/Application Support/AgyBar/browser-profiles/<uuid>`.
/// - First login opens a pure system browser window with ZERO debugging/automation flags (100% Passkey / 2FA compatible, never triggers Google's "This browser or app may not be secure" block, never touches personal browser cookies).
/// - All subsequent syncs run silently in `--headless=new` background mode without popping any window or asking to re-login.
@MainActor
final class AccountWebSyncController: ObservableObject {
    @Published var statusText: String = ""
    @Published var shortMenuBarStatus: String? = nil
    @Published var isSyncing: Bool = false

    private var syncTask: Task<Void, Never>?
    private var loginPanel: LoginGuidePanelController?
    private nonisolated(unsafe) var activeProcess: Process?

    static var profilesRootDir: URL {
        LocalStore.supportDir.appendingPathComponent("browser-profiles", isDirectory: true)
    }

    static func profileDir(for accountId: UUID) -> URL {
        profilesRootDir.appendingPathComponent(accountId.uuidString, isDirectory: true)
    }

    static func hasSavedProfile(for accountId: UUID) -> Bool {
        let verifiedMarker = profileDir(for: accountId)
            .appendingPathComponent(".google_auth_verified")
            .path
        return FileManager.default.fileExists(atPath: verifiedMarker)
    }

    static func markProfileAuthenticated(for accountId: UUID, email: String) {
        let marker = profileDir(for: accountId).appendingPathComponent(".google_auth_verified")
        try? email.data(using: .utf8)?.write(to: marker, options: .atomic)
    }

    static func pruneOrphanedProfiles(keeping validIds: Set<UUID>) {
        let validNames = Set(validIds.map { $0.uuidString.uppercased() })
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: profilesRootDir,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in items {
            if !validNames.contains(url.lastPathComponent.uppercased()) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func findInstalledChromiumExecutable() -> (name: String, path: String)? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "\(home)/Applications"]
        let browsers: [(String, String)] = [
            ("Google Chrome", "Google Chrome.app/Contents/MacOS/Google Chrome"),
            ("Brave", "Brave Browser.app/Contents/MacOS/Brave Browser"),
            ("Microsoft Edge", "Microsoft Edge.app/Contents/MacOS/Microsoft Edge"),
            ("Arc", "Arc.app/Contents/MacOS/Arc"),
            ("Chromium", "Chromium.app/Contents/MacOS/Chromium"),
            ("Vivaldi", "Vivaldi.app/Contents/MacOS/Vivaldi"),
            ("Chrome for Testing", "Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        ]
        for root in roots {
            for (name, rel) in browsers {
                let full = "\(root)/\(rel)"
                if FileManager.default.isExecutableFile(atPath: full) {
                    return (name, full)
                }
            }
        }
        return nil
    }

    func cancelActiveSync() {
        syncTask?.cancel()
        syncTask = nil
        loginPanel?.close()
        loginPanel = nil
        terminateActiveBrowserImmediately()
        isSyncing = false
        shortMenuBarStatus = nil
        statusText = "已停止同步"
    }

    nonisolated func terminateActiveBrowserImmediately() {
        guard let proc = activeProcess else { return }
        if proc.isRunning {
            let pid = proc.processIdentifier
            proc.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                if proc.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }
        activeProcess = nil
    }

    static func removeIsolatedProfile(for accountId: UUID) {
        let dir = profileDir(for: accountId)
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 600_000_000)
            try? FileManager.default.removeItem(at: dir)
        }
    }

    func startSync(
        for account: GoogleAccountRecord,
        forceInteractiveLogin: Bool,
        wipeSessionFirst: Bool,
        onCheckDuplicateEmail: @escaping (String) -> GoogleAccountRecord?,
        onResolveDuplicateKeepExisting: @escaping (GoogleAccountRecord) -> Void,
        onLoginCancelledForNewAccount: @escaping () -> Void,
        onComplete: @escaping (WebSyncResult) -> Void,
        onError: @escaping (String) -> Void
    ) {
        cancelActiveSync()

        guard let browser = Self.findInstalledChromiumExecutable() else {
            onError(BrowserEngineError.noChromiumBrowserInstalled.localizedDescription)
            return
        }

        isSyncing = true
        let profileURL = Self.profileDir(for: account.id)

        syncTask = Task { @MainActor in
            defer {
                self.isSyncing = false
                self.shortMenuBarStatus = nil
            }

            do {
                if wipeSessionFirst {
                    statusText = "正在清空当前账号隔离登录态..."
                    shortMenuBarStatus = "清理中..."
                    try? FileManager.default.removeItem(at: profileURL)
                }

                try FileManager.default.createDirectory(at: profileURL, withIntermediateDirectories: true)

                var needInteractive = forceInteractiveLogin || wipeSessionFirst || !Self.hasSavedProfile(for: account.id)

                // Attempt silent headless background sync first whenever a profile already exists on disk
                if !needInteractive {
                    do {
                        let outcome = try await runHeadlessScrapeSession(
                            browserPath: browser.path,
                            profileURL: profileURL,
                            account: account,
                            onCheckDuplicateEmail: onCheckDuplicateEmail
                        )
                        switch outcome {
                        case .completed(let res):
                            statusText = "✅ \(res.summaryMessage)"
                            onComplete(res)
                            return
                        case .duplicateDetected(let email, let existing):
                            await presentDuplicateAlert(
                                email: email,
                                existing: existing,
                                account: account,
                                onReloginDifferentAccount: { [weak self = self] in
                                    self?.startSync(
                                        for: account,
                                        forceInteractiveLogin: true,
                                        wipeSessionFirst: true,
                                        onCheckDuplicateEmail: onCheckDuplicateEmail,
                                        onResolveDuplicateKeepExisting: onResolveDuplicateKeepExisting,
                                        onLoginCancelledForNewAccount: onLoginCancelledForNewAccount,
                                        onComplete: onComplete,
                                        onError: onError
                                    )
                                },
                                onKeepExisting: {
                                    onResolveDuplicateKeepExisting(existing)
                                }
                            )
                            return
                        }
                    } catch BrowserEngineError.sessionNeedsInteractiveLogin {
                        needInteractive = true
                    }
                }

                if Task.isCancelled { return }

                // First-time or expired session: launch a PURE system browser window (zero debugging flags!)
                if needInteractive {
                    statusText = "🔐 请在弹出的 \(browser.name) 纯净窗口登录 Google，完成后点浮动条「我已登录」"
                    shortMenuBarStatus = "待登录..."

                    try await runInteractiveBrowserLogin(
                        browserName: browser.name,
                        browserPath: browser.path,
                        profileURL: profileURL
                    )
                }

                if Task.isCancelled { return }

                // Now cookies are persisted cleanly on disk — run silent headless sync!
                let outcome: ScrapeOutcome
                do {
                    outcome = try await runHeadlessScrapeSession(
                        browserPath: browser.path,
                        profileURL: profileURL,
                        account: account,
                        onCheckDuplicateEmail: onCheckDuplicateEmail
                    )
                } catch BrowserEngineError.sessionNeedsInteractiveLogin {
                    let msg = "尚未检测到 Google 登录态，请在浏览器完成登录看到 Google Cloud 页面后再点「我已登录」"
                    statusText = "⚠️ \(msg)"
                    onLoginCancelledForNewAccount()
                    onError(msg)
                    return
                }

                switch outcome {
                case .completed(let res):
                    statusText = "✅ \(res.summaryMessage)"
                    onComplete(res)
                case .duplicateDetected(let email, let existing):
                    await presentDuplicateAlert(
                        email: email,
                        existing: existing,
                        account: account,
                        onReloginDifferentAccount: { [weak self = self] in
                            self?.startSync(
                                for: account,
                                forceInteractiveLogin: true,
                                wipeSessionFirst: true,
                                onCheckDuplicateEmail: onCheckDuplicateEmail,
                                onResolveDuplicateKeepExisting: onResolveDuplicateKeepExisting,
                                onLoginCancelledForNewAccount: onLoginCancelledForNewAccount,
                                onComplete: onComplete,
                                onError: onError
                            )
                        },
                        onKeepExisting: {
                            onResolveDuplicateKeepExisting(existing)
                        }
                    )
                }
            } catch is CancellationError {
                onLoginCancelledForNewAccount()
            } catch BrowserEngineError.loginCancelledByUser {
                statusText = "已取消登录"
                onLoginCancelledForNewAccount()
            } catch {
                let msg = error.localizedDescription
                statusText = "⚠️ \(msg)"
                onLoginCancelledForNewAccount()
                onError(msg)
            }
        }
    }

    // MARK: - Duplicate Account Native Alert

    private func presentDuplicateAlert(
        email: String,
        existing: GoogleAccountRecord,
        account: GoogleAccountRecord,
        onReloginDifferentAccount: @escaping () -> Void,
        onKeepExisting: @escaping () -> Void
    ) async {
        statusText = "⚠️ 重复账号：\(email) 已存在于「\(existing.alias)」"
        shortMenuBarStatus = nil

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "检测到重复的 Google 账号"
        alert.informativeText = "你刚刚登录的 \(email) 已经存在于「\(existing.alias)」中，无需重复绑定。\n\n• 想添加你的第二个 Google 账号：点「换其他账号重新登录」（会自动清空刚才的隔离登录态）。\n• 不需要第二个账号：点「切回已有账号并移除重复项」。"
        alert.addButton(withTitle: "换其他账号重新登录")
        alert.addButton(withTitle: "切回「\(existing.alias)」并移除重复项")

        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn {
            onReloginDifferentAccount()
        } else {
            onKeepExisting()
        }
    }

    // MARK: - Phase 1: Pure System Browser Interactive Login (ZERO Debugging/Automation Flags)

    private enum InteractiveLoginOutcome {
        case confirmed
        case browserExited
        case cancelled
        case timedOut
    }

    private func runInteractiveBrowserLogin(
        browserName: String,
        browserPath: String,
        profileURL: URL
    ) async throws {
        cleanStaleProfileLocks(profileURL)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: browserPath)
        proc.arguments = BrowserLaunchArgs.interactiveLogin(
            profilePath: profileURL.path,
            initialURL: "https://console.cloud.google.com/billing"
        )
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            throw BrowserEngineError.launchFailed(error.localizedDescription)
        }
        self.activeProcess = proc

        // Watchdog for browser manual quit (e.g. Cmd+Q) and 5-minute timeout
        var watchTask: Task<Void, Never>? = nil
        let panel = LoginGuidePanelController()
        self.loginPanel = panel

        defer {
            watchTask?.cancel()
            panel.close()
            if self.loginPanel === panel {
                self.loginPanel = nil
            }
        }

        let outcome: InteractiveLoginOutcome = await withCheckedContinuation { continuation in
            var resumed = false
            @MainActor func finishOnce(_ value: InteractiveLoginOutcome) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }

            panel.show(
                browserName: browserName,
                onConfirm: { finishOnce(.confirmed) },
                onCancel: { finishOnce(.cancelled) }
            )

            watchTask = Task { @MainActor in
                // Poll every 0.5s up to 5 minutes (600 ticks)
                for _ in 0..<600 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if Task.isCancelled {
                        finishOnce(.cancelled)
                        return
                    }
                    if !proc.isRunning {
                        finishOnce(.browserExited)
                        return
                    }
                }
                finishOnce(.timedOut)
            }
        }

        watchTask?.cancel()
        panel.close()
        self.loginPanel = nil

        switch outcome {
        case .confirmed:
            await Self.gracefullyQuitProcess(proc)
            self.activeProcess = nil
            // Allow Chromium SQLite WAL flush before opening headless profile
            try? await Task.sleep(nanoseconds: 400_000_000)
            return
        case .browserExited:
            self.activeProcess = nil
            try? await Task.sleep(nanoseconds: 400_000_000)
            return
        case .cancelled:
            await Self.gracefullyQuitProcess(proc)
            self.activeProcess = nil
            throw BrowserEngineError.loginCancelledByUser
        case .timedOut:
            await Self.gracefullyQuitProcess(proc)
            self.activeProcess = nil
            throw BrowserEngineError.loginTimedOut
        }
    }

    // MARK: - Phase 2: Silent Headless Background Sync Over Localhost CDP

    private enum ScrapeOutcome {
        case completed(WebSyncResult)
        case duplicateDetected(email: String, existing: GoogleAccountRecord)
    }

    private func runHeadlessScrapeSession(
        browserPath: String,
        profileURL: URL,
        account: GoogleAccountRecord,
        onCheckDuplicateEmail: @escaping (String) -> GoogleAccountRecord?
    ) async throws -> ScrapeOutcome {
        statusText = "后台静默同步 0/3：正在核验登录状态..."
        shortMenuBarStatus = "同步 0/3"

        cleanStaleProfileLocks(profileURL)
        let session = try await launchHeadlessCDPProcess(
            browserPath: browserPath,
            profileURL: profileURL,
            initialURL: "about:blank"
        )

        defer {
            self.activeProcess = nil
            Task.detached { [session] in
                await Self.gracefullyCloseBrowser(session)
            }
        }

        // Fast pre-check: confirm Google SID / __Secure-1PSID cookie exists in jar before navigating
        if !(await hasAuthenticatedGoogleCookies(port: session.port, browserWSPath: session.browserWSPath)) {
            throw BrowserEngineError.sessionNeedsInteractiveLogin
        }

        guard let pageWSURL = await waitForFirstPageWebSocket(port: session.port, maxSeconds: 10) else {
            throw BrowserEngineError.cdpPortTimeout
        }

        let cdp = CDPPageClient(wsURL: pageWSURL)
        defer { cdp.close() }

        // Ensure clean desktop User-Agent (strip "HeadlessChrome" -> "Chrome") & 1280x900 desktop layout
        if let cleanUA = await fetchCleanUserAgent(port: session.port) {
            _ = try? await cdp.call("Network.enable")
            _ = try? await cdp.call("Network.setUserAgentOverride", params: ["userAgent": cleanUA])
        }
        _ = try? await cdp.call("Emulation.setDeviceMetricsOverride", params: [
            "width": 1280,
            "height": 900,
            "deviceScaleFactor": 2,
            "mobile": false
        ])

        var detectedEmail: String? = account.email.isEmpty ? nil : account.email
        var detectedBillingId: String? = account.billingAccountId.isEmpty ? nil : account.billingAccountId
        var detectedPlan: String? = nil
        var detectedTrialUpgraded: Bool? = nil
        var foundCredits: [CreditBucket] = []
        var benefitsAction: Bool? = nil
        var flowResult: (Double, String)? = nil

        var debugLines: [String] = [
            "=== Agy Bar Sync Debug @ \(ISO8601DateFormatter().string(from: Date())) ===",
            "accountAlias=\(account.alias) existingBillingId=\(account.billingAccountId)"
        ]
        defer {
            let logURL = LocalStore.supportDir.appendingPathComponent("last_sync_debug.log")
            let body = debugLines.joined(separator: "\n") + "\n"
            try? FileManager.default.createDirectory(at: LocalStore.supportDir, withIntermediateDirectories: true)
            try? body.data(using: .utf8)?.write(to: logURL, options: .atomic)
        }

        // Step 0: Verify signed-in Google email on myaccount.google.com/email (rejecting /intro logged-out page!)
        try await cdp.navigate("https://myaccount.google.com/email")
        let authOK = try await waitForSettledNonAuthPage(cdp, expectedHost: "myaccount.google.com", maxSeconds: 14)
        let afterEmailHref = ((try? await cdp.evalString("location.href")) ?? "").lowercased()
        debugLines.append("step0 url=\(afterEmailHref) authOK=\(authOK)")
        if !authOK || afterEmailHref.contains("/intro") {
            throw BrowserEngineError.sessionNeedsInteractiveLogin
        }

        if let liveEmail = try await pollSignedInEmail(cdp, maxSeconds: 6) {
            detectedEmail = liveEmail
        }
        debugLines.append("step0 detectedEmail=\(detectedEmail ?? "nil")")

        // Immediate duplicate account check (within ~2 seconds!)
        if let em = detectedEmail, let existing = onCheckDuplicateEmail(em) {
            return .duplicateDetected(email: em, existing: existing)
        }
        if let em = detectedEmail {
            Self.markProfileAuthenticated(for: account.id, email: em)
        }

        // Step 1: GCP Billing Discovery, Credits Table & Overview Card Fallback
        statusText = "后台静默同步 1/3：正在读取 GCP 赠金余额与到期日..."
        shortMenuBarStatus = "同步 1/3"

        var candidateBillingIds: [String] = []
        if let existingBid = detectedBillingId, !existingBid.isEmpty {
            candidateBillingIds.append(existingBid)
        }
        var visitedBillingRoot = false

        let billingStart = candidateBillingIds.first.map { "https://console.cloud.google.com/billing/\($0)/credits/all" }
            ?? "https://console.cloud.google.com/billing"
        if candidateBillingIds.isEmpty {
            visitedBillingRoot = true
        }

        try await cdp.navigate(billingStart)
        let billingSettled = try await waitForSettledNonAuthPage(
            cdp,
            expectedHost: "console.cloud.google.com",
            expectedPathSubstring: candidateBillingIds.isEmpty ? nil : "/credits",
            maxSeconds: 20
        )
        debugLines.append("step1 initialNav=\(billingStart) settled=\(billingSettled) href=\((try? await cdp.evalString("location.href")) ?? "")")

        if billingSettled {
            let meta = try await pollConsoleMeta(cdp, maxSeconds: 15)
            debugLines.append("step1 meta lang=\(meta.lang ?? "") email=\(meta.email ?? "") billingIds=\(meta.billingIds) trialUpgraded=\(String(describing: meta.trialUpgraded))")

            if let em = meta.email, !em.isEmpty, detectedEmail == nil {
                detectedEmail = em
                if let existing = onCheckDuplicateEmail(em) {
                    return .duplicateDetected(email: em, existing: existing)
                }
            }
            for bid in meta.billingIds where !candidateBillingIds.contains(bid) {
                candidateBillingIds.append(bid)
            }
            if let upg = meta.trialUpgraded {
                detectedTrialUpgraded = upg
            }

            // Try candidate billing IDs (up to 3) until credits are found
            var checkedIds = Set<String>()
            var idx = 0
            while idx < candidateBillingIds.count && checkedIds.count < 3 && foundCredits.isEmpty {
                let bid = candidateBillingIds[idx]
                idx += 1
                guard !checkedIds.contains(bid) else { continue }
                checkedIds.insert(bid)

                let creditsURL = "https://console.cloud.google.com/billing/\(bid)/credits/all"
                let curHref = (try? await cdp.evalString("location.href")) ?? ""
                if !curHref.contains(bid) || !curHref.contains("/credits") {
                    try await cdp.navigate(creditsURL)
                    _ = try await waitForSettledNonAuthPage(
                        cdp,
                        expectedHost: "console.cloud.google.com",
                        expectedPathSubstring: "/credits",
                        maxSeconds: 20
                    )
                }

                let rawCredits = try await pollGCPCreditsTableText(cdp, maxSeconds: 22)
                if rawCredits.localizedCaseInsensitiveContains("FreeTrialUpgrade:") {
                    detectedTrialUpgraded = true
                }
                let parsed = Parsers.parseGCPCreditsText(rawCredits)
                debugLines.append("step1 bid=\(bid) /credits/all href=\((try? await cdp.evalString("location.href")) ?? "") rawLen=\(rawCredits.count) parsedCount=\(parsed.count)")
                debugLines.append("--- rawCredits (\(bid)) ---\n\(String(rawCredits.prefix(2000)))")

                if !parsed.isEmpty {
                    detectedBillingId = bid
                    foundCredits = parsed
                    break
                }

                // Overview card fallback on /billing/{bid}
                let overviewURL = "https://console.cloud.google.com/billing/\(bid)"
                try await cdp.navigate(overviewURL)
                if try await waitForSettledNonAuthPage(
                    cdp,
                    expectedHost: "console.cloud.google.com",
                    expectedPathSubstring: bid,
                    maxSeconds: 14
                ) {
                    let overviewText = try await pollOverviewTrialText(cdp, maxSeconds: 10)
                    let overviewParsed = Parsers.parseGCPCreditsText(overviewText)
                    debugLines.append("step1 bid=\(bid) overview rawLen=\(overviewText.count) parsedCount=\(overviewParsed.count)")
                    if !overviewParsed.isEmpty {
                        detectedBillingId = bid
                        foundCredits = overviewParsed
                        break
                    }
                }

                // If existing/first billing ID yielded 0 credits and we started straight on /credits/all,
                // inspect /billing root to discover any other billing accounts owned by this user!
                if idx == candidateBillingIds.count && !visitedBillingRoot && foundCredits.isEmpty {
                    visitedBillingRoot = true
                    try await cdp.navigate("https://console.cloud.google.com/billing")
                    if try await waitForSettledNonAuthPage(cdp, expectedHost: "console.cloud.google.com", maxSeconds: 16) {
                        let rootMeta = try await pollConsoleMeta(cdp, maxSeconds: 12)
                        debugLines.append("step1 billingRoot fallback ids=\(rootMeta.billingIds)")
                        for extraBid in rootMeta.billingIds where !candidateBillingIds.contains(extraBid) {
                            candidateBillingIds.append(extraBid)
                        }
                    }
                }
            }

            if detectedBillingId == nil {
                detectedBillingId = candidateBillingIds.first
            }
        }

        // Step 2: Google Developer Program Benefits
        statusText = "后台静默同步 2/3：正在检查月度 $100/$40/$10 赠金领取状态..."
        shortMenuBarStatus = "同步 2/3"
        try await cdp.navigate("https://me.developers.google.com/benefits")
        if try await waitForSettledNonAuthPage(cdp, expectedHost: "developers.google.com", maxSeconds: 14) {
            let benText = try await pollPageText(cdp, maxSeconds: 12) { txt in
                txt.localizedCaseInsensitiveContains("Gen AI") ||
                txt.localizedCaseInsensitiveContains("Monthly Google Skills") ||
                txt.localizedCaseInsensitiveContains("No benefits")
            }
            if !benText.isEmpty {
                let parsedBen = Parsers.parseBenefitsPage(benText)
                benefitsAction = parsedBen.actionRequired
                if let p = parsedBen.detectedPlan {
                    detectedPlan = p
                }
            }
        }

        // Step 3: Google Flow AI Credits
        statusText = "后台静默同步 3/3：正在读取 Google Flow 剩余积分..."
        shortMenuBarStatus = "同步 3/3"
        try await cdp.navigate("https://flow.google.com/")
        if try await waitForSettledNonAuthPage(cdp, expectedHost: "google", maxSeconds: 14) {
            let flowText = try await inspectFlowCreditsText(cdp, maxSeconds: 10)
            if let fl = Parsers.parseFlowCreditsFromText(flowText) {
                flowResult = fl
            }
            if detectedEmail == nil,
               let em = Parsers.firstCapture(in: flowText, pattern: #"\b([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})\b"#) {
                detectedEmail = em
            }
        }

        debugLines.append("step2 benefitsAction=\(String(describing: benefitsAction)) detectedPlan=\(detectedPlan ?? "nil")")
        debugLines.append("step3 flow=\(flowResult.map { "\($0.0) reset=\($0.1)" } ?? "nil") finalBillingId=\(detectedBillingId ?? "nil") finalCredits=\(foundCredits.count)")

        if let em = detectedEmail, let existing = onCheckDuplicateEmail(em) {
            return .duplicateDetected(email: em, existing: existing)
        }
        if let em = detectedEmail {
            Self.markProfileAuthenticated(for: account.id, email: em)
        }

        var parts: [String] = []
        if let em = detectedEmail { parts.append(em) }
        parts.append("GCP 赠金 \(foundCredits.count) 笔")
        if let fl = flowResult { parts.append("Flow \(Int(fl.0)) CR") }
        if benefitsAction == true { parts.append("⚠️ 本月赠金待领") }
        let summary = "同步完成：" + parts.joined(separator: " · ")

        return .completed(WebSyncResult(
            detectedEmail: detectedEmail,
            detectedBillingId: detectedBillingId,
            detectedPlan: detectedPlan,
            detectedTrialUpgraded: detectedTrialUpgraded,
            gcpCredits: foundCredits,
            benefitsActionRequired: benefitsAction,
            flowCredits: flowResult,
            summaryMessage: summary
        ))
    }

    // MARK: - Process & CDP Launch Helpers

    private struct BrowserSession: Sendable {
        let process: Process
        let port: Int
        let browserWSPath: String
    }

    private func cleanStaleProfileLocks(_ profileURL: URL) {
        let fm = FileManager.default
        for lockName in ["DevToolsActivePort", "SingletonLock", "SingletonCookie", "SingletonSocket"] {
            try? fm.removeItem(at: profileURL.appendingPathComponent(lockName))
        }
    }

    private func launchHeadlessCDPProcess(
        browserPath: String,
        profileURL: URL,
        initialURL: String
    ) async throws -> BrowserSession {
        let portFile = profileURL.appendingPathComponent("DevToolsActivePort")
        try? FileManager.default.removeItem(at: portFile)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: browserPath)
        proc.arguments = BrowserLaunchArgs.headlessCDP(
            profilePath: profileURL.path,
            initialURL: initialURL
        )
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            throw BrowserEngineError.launchFailed(error.localizedDescription)
        }
        self.activeProcess = proc

        for _ in 0..<50 {
            try Task.checkCancellation()
            if let content = try? String(contentsOf: portFile, encoding: .utf8) {
                let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }
                if lines.count >= 2, let port = Int(lines[0]) {
                    return BrowserSession(process: proc, port: port, browserWSPath: lines[1])
                }
            }
            if !proc.isRunning {
                break
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        terminateActiveBrowserImmediately()
        throw BrowserEngineError.cdpPortTimeout
    }

    private static func gracefullyQuitProcess(_ proc: Process) async {
        guard proc.isRunning else { return }
        let pid = proc.processIdentifier
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else {
            proc.terminate()
        }

        // Wait up to 5s for clean Cmd+Q shutdown & SQLite cookie WAL flush
        for _ in 0..<25 {
            if !proc.isRunning { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        if proc.isRunning {
            proc.terminate()
            try? await Task.sleep(nanoseconds: 500_000_000)
            if proc.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    private nonisolated static func gracefullyCloseBrowser(_ session: BrowserSession) async {
        guard session.process.isRunning else { return }
        if let wsURL = URL(string: "ws://127.0.0.1:\(session.port)\(session.browserWSPath)") {
            let ws = URLSession.shared.webSocketTask(with: wsURL)
            ws.resume()
            let closeMsg = #"{"id":9999,"method":"Browser.close","params":{}}"#
            try? await ws.send(.string(closeMsg))
            ws.cancel(with: .normalClosure, reason: nil)
        }

        for _ in 0..<15 {
            if !session.process.isRunning { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        if session.process.isRunning {
            let pid = session.process.processIdentifier
            session.process.terminate()
            try? await Task.sleep(nanoseconds: 400_000_000)
            if session.process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    private struct CDPTargetInfo {
        let url: String
        let wsURL: String
    }

    private func fetchCDPPages(port: Int) async -> [CDPTargetInfo]? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/json/list"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        return arr.compactMap { item in
            guard (item["type"] as? String) == "page",
                  let u = item["url"] as? String,
                  let ws = item["webSocketDebuggerUrl"] as? String else { return nil }
            return CDPTargetInfo(url: u, wsURL: ws)
        }
    }

    private func waitForFirstPageWebSocket(port: Int, maxSeconds: Int) async -> URL? {
        for _ in 0..<(maxSeconds * 4) {
            if let pages = await fetchCDPPages(port: port),
               let first = pages.first,
               let wsURL = URL(string: first.wsURL) {
                return wsURL
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }

    private func fetchCleanUserAgent(port: Int) async -> String? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/json/version"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ua = obj["User-Agent"] as? String else {
            return nil
        }
        return ua.replacingOccurrences(of: "HeadlessChrome/", with: "Chrome/")
    }

    private func hasAuthenticatedGoogleCookies(port: Int, browserWSPath: String) async -> Bool {
        guard let wsURL = URL(string: "ws://127.0.0.1:\(port)\(browserWSPath)") else { return false }
        let ws = URLSession.shared.webSocketTask(with: wsURL)
        ws.maximumMessageSize = 8 * 1024 * 1024
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        do {
            try await ws.send(.string(#"{"id":1,"method":"Storage.getCookies","params":{}}"#))
            let msg = try await ws.receive()
            guard case .string(let text) = msg,
                  let data = text.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cookies = (obj["result"] as? [String: Any])?["cookies"] as? [[String: Any]] else {
                return false
            }
            let authCookieNames: Set<String> = ["SID", "__Secure-1PSID", "__Secure-3PSID", "HSID"]
            return cookies.contains { c in
                guard let name = c["name"] as? String,
                      let domain = (c["domain"] as? String)?.lowercased(),
                      let val = c["value"] as? String else { return false }
                return authCookieNames.contains(name) && domain.hasSuffix("google.com") && !val.isEmpty
            }
        } catch {
            return false
        }
    }

    nonisolated static func isGoogleAuthURL(_ urlStr: String) -> Bool {
        let lower = urlStr.lowercased()
        return lower.contains("accounts.google.com") ||
               lower.contains("accounts.youtube.com") ||
               lower.contains("/signin") ||
               lower.contains("/servicelogin") ||
               lower.contains("consent.google.com") ||
               lower.contains("gds.google.com")
    }

    // MARK: - DOM Inspection Routines Over Headless CDP

    private func waitForSettledNonAuthPage(
        _ cdp: CDPPageClient,
        expectedHost: String,
        expectedPathSubstring: String? = nil,
        maxSeconds: Int
    ) async throws -> Bool {
        for _ in 0..<(maxSeconds * 2) {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 500_000_000)
            let stateJS = "JSON.stringify({ href: location.href || '', ready: document.readyState || '' })"
            guard let raw = try? await cdp.evalString(stateJS),
                  let d = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: String] else {
                continue
            }
            let href = obj["href"] ?? ""
            let ready = obj["ready"] ?? ""
            if href.isEmpty || href == "about:blank" { continue }

            if Self.isGoogleAuthURL(href) {
                // Allow brief SSO cookie redirect before declaring logged-out
                try await Task.sleep(nanoseconds: 2_200_000_000)
                let after = (try? await cdp.evalString("location.href")) ?? ""
                if Self.isGoogleAuthURL(after) || after.isEmpty {
                    return false
                }
            }

            let matchesHost = href.lowercased().contains(expectedHost.lowercased())
            let matchesPath = expectedPathSubstring.map { href.lowercased().contains($0.lowercased()) } ?? true
            if (ready == "interactive" || ready == "complete") && matchesHost && matchesPath {
                try await Task.sleep(nanoseconds: 900_000_000)
                let settled = (try? await cdp.evalString("location.href")) ?? ""
                let settledPathOK = expectedPathSubstring.map { settled.lowercased().contains($0.lowercased()) } ?? true
                if !Self.isGoogleAuthURL(settled) && settledPathOK {
                    return true
                }
            }
        }
        let finalHref = (try? await cdp.evalString("location.href")) ?? ""
        let finalPathOK = expectedPathSubstring.map { finalHref.lowercased().contains($0.lowercased()) } ?? true
        return !finalHref.isEmpty &&
               finalHref != "about:blank" &&
               !Self.isGoogleAuthURL(finalHref) &&
               finalHref.lowercased().contains(expectedHost.lowercased()) &&
               finalPathOK
    }

    private func pollSignedInEmail(_ cdp: CDPPageClient, maxSeconds: Int) async throws -> String? {
        let js = """
        (() => {
          const emailRe = /\\b([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,})\\b/;
          const html = document.documentElement ? document.documentElement.innerHTML : '';
          const wiz = html.match(/"oPEP7c"\\s*:\\s*"([^"@]+@[^"]+)"/);
          if (wiz && wiz[1]) return wiz[1];

          const roots = [document];
          document.querySelectorAll('*').forEach(el => { if (el.shadowRoot) roots.push(el.shadowRoot); });
          for (const r of roots) {
            for (const el of r.querySelectorAll('[data-email], [aria-label*="@"]')) {
              const raw = el.getAttribute('data-email') || el.getAttribute('aria-label') || '';
              const m = raw.match(emailRe);
              if (m && m[1]) return m[1];
            }
          }

          if (location.hostname.includes('myaccount.google.com')) {
            const mainEl = document.querySelector('main, [role="main"]') || document.body;
            if (mainEl) {
              const m = (mainEl.innerText || '').match(emailRe);
              if (m && m[1]) return m[1];
            }
          }
          return '';
        })()
        """
        for _ in 0..<maxSeconds {
            try Task.checkCancellation()
            if let em = try? await cdp.evalString(js), !em.isEmpty, em.contains("@") {
                return em.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return nil
    }

    private func pollConsoleMeta(_ cdp: CDPPageClient, maxSeconds: Int) async throws -> (email: String?, billingIds: [String], trialUpgraded: Bool?, lang: String?) {
        let js = """
        (() => {
          const roots = [document];
          document.querySelectorAll('*').forEach(el => { if (el.shadowRoot) roots.push(el.shadowRoot); });

          const href = location.href || '';
          const seen = new Set();
          const billingIds = [];
          const pushId = (id) => {
            if (!id) return;
            const norm = id.toUpperCase();
            if (!seen.has(norm) && billingIds.length < 6) {
              seen.add(norm);
              billingIds.push(norm);
            }
          };

          const mUrl = href.match(/\\/billing\\/([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})/i);
          if (mUrl) pushId(mUrl[1]);

          for (const r of roots) {
            for (const a of r.querySelectorAll('a[href*="/billing/"]')) {
              const m = (a.getAttribute('href') || '').match(/\\/billing\\/([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})/i);
              if (m) pushId(m[1]);
            }
          }

          const bodyText = document.body ? document.body.innerText : '';
          const idGlobalRe = /\\b([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})\\b/g;
          for (const m of bodyText.matchAll(idGlobalRe)) {
            pushId(m[1]);
          }

          let email = '';
          for (const r of roots) {
            for (const el of r.querySelectorAll('[data-email], [aria-label*="@"]')) {
              const raw = el.getAttribute('data-email') || el.getAttribute('aria-label') || '';
              const m = raw.match(/([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,})/);
              if (m) { email = m[1]; break; }
            }
            if (email) break;
          }

          const noBilling = /No billing accounts|Create account|Start free|Try for free|还没有结算账号|没有结算账号/i.test(bodyText);
          let trialState = '';
          if (/You are not billed during your Free Trial|Free Trial status|免费试用期间/i.test(bodyText)) {
            trialState = 'trial';
          } else if (billingIds.length > 0 && /Account type\\s*Paid|Paid account|付费账号/i.test(bodyText)) {
            trialState = 'paid';
          }

          const lang = document.documentElement ? (document.documentElement.lang || '') : '';
          return JSON.stringify({ email, billingIds, noBilling: noBilling ? '1' : '0', trialState, lang });
        })()
        """
        var lastEmail: String? = nil
        var lastBids: [String] = []
        var lastUpgraded: Bool? = nil
        var lastLang: String? = nil

        for _ in 0..<maxSeconds {
            try Task.checkCancellation()
            if let raw = try? await cdp.evalString(js),
               let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let em = obj["email"] as? String, !em.isEmpty { lastEmail = em }
                if let bids = obj["billingIds"] as? [String], !bids.isEmpty { lastBids = bids }
                if let ts = obj["trialState"] as? String {
                    if ts == "trial" { lastUpgraded = false }
                    if ts == "paid" { lastUpgraded = true }
                }
                if let lg = obj["lang"] as? String, !lg.isEmpty { lastLang = lg }

                if !lastBids.isEmpty || (obj["noBilling"] as? String) == "1" {
                    return (lastEmail, lastBids, lastUpgraded, lastLang)
                }
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return (lastEmail, lastBids, lastUpgraded, lastLang)
    }

    private func pollGCPCreditsTableText(_ cdp: CDPPageClient, maxSeconds: Int) async throws -> String {
        let js = """
        (() => {
          const roots = [document];
          document.querySelectorAll('*').forEach(el => { if (el.shadowRoot) roots.push(el.shadowRoot); });

          const curRe = /(US\\$|HK\\$|NT\\$|CA\\$|A\\$|S\\$|\\$|€|£|¥|USD|EUR|GBP|JPY|CNY|HKD|TWD|CAD|AUD|SGD)/i;
          const rows = [];
          for (const r of roots) {
            for (const tr of r.querySelectorAll('cfc-table tr, tbody tr, [role="row"]')) {
              if (tr.closest('thead') || tr.querySelector('[role="columnheader"]')) continue;
              const thCount = tr.querySelectorAll('th').length;
              const tdCount = tr.querySelectorAll('td, [role="gridcell"], [role="cell"]').length;
              if (thCount > 1 && tdCount === 0) continue;

              const txt = (tr.innerText || '').trim();
              if (curRe.test(txt)) {
                rows.push(txt);
              }
            }
          }
          if (rows.length > 0) {
            return '---STRUCTURED-ROWS---\\n' + rows.join('\\n---ROW---\\n');
          }
          return document.body ? document.body.innerText : '';
        })()
        """
        let keywords = [
            "Welcome credit", "Free Trial", "Developer Program", "CREDIT_TYPE",
            "Promotional", "Google Cloud", "欢迎赠金", "免费试用", "赠金", "可用"
        ]
        let emptyMarkers = ["No credits", "没有赠金", "暂无赠金", "0 – 0 of 0"]
        var latest = ""
        for _ in 0..<maxSeconds {
            try Task.checkCancellation()
            if let txt = try? await cdp.evalString(js) {
                latest = txt
                if txt.contains("---STRUCTURED-ROWS---") {
                    return txt
                }
                if !Parsers.extractCurrencyAmounts(in: txt).isEmpty &&
                   keywords.contains(where: { txt.localizedCaseInsensitiveContains($0) }) {
                    return txt
                }
                if emptyMarkers.contains(where: { txt.localizedCaseInsensitiveContains($0) }) {
                    return txt
                }
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return latest
    }

    private func pollOverviewTrialText(_ cdp: CDPPageClient, maxSeconds: Int) async throws -> String {
        let markers = ["Welcome credit", "Free Trial", "免费试用", "欢迎赠金", "Out of"]
        return try await pollPageText(cdp, maxSeconds: maxSeconds) { txt in
            !Parsers.extractCurrencyAmounts(in: txt).isEmpty &&
            markers.contains(where: { txt.localizedCaseInsensitiveContains($0) })
        }
    }

    private func inspectFlowCreditsText(_ cdp: CDPPageClient, maxSeconds: Int) async throws -> String {
        let clickAccountJS = """
        (() => {
          const btns = Array.from(document.querySelectorAll('button, [role="button"]'));
          for (const b of btns) {
            const label = (b.getAttribute('aria-label') || b.innerText || '').toLowerCase();
            if (label.includes('account details') || label.includes('账号详情') || label.includes('google account')) {
              b.click();
              return 'clicked';
            }
          }
          return '';
        })()
        """
        let readDialogAndBodyJS = """
        (() => {
          const dlg = document.querySelector('[role="dialog"]');
          const dlgTxt = dlg ? dlg.innerText : '';
          const bodyTxt = document.body ? document.body.innerText : '';
          return dlgTxt + '\\n' + bodyTxt;
        })()
        """
        var openedDialog = false
        var latest = ""
        for _ in 0..<maxSeconds {
            try Task.checkCancellation()
            if !openedDialog {
                if let res = try? await cdp.evalString(clickAccountJS), res == "clicked" {
                    openedDialog = true
                    try await Task.sleep(nanoseconds: 1_200_000_000)
                }
            }
            if let txt = try? await cdp.evalString(readDialogAndBodyJS) {
                latest = txt
                if Parsers.parseFlowCreditsFromText(txt) != nil {
                    return txt
                }
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return latest
    }

    private func pollPageText(_ cdp: CDPPageClient, maxSeconds: Int, predicate: (String) -> Bool) async throws -> String {
        var latest = ""
        for _ in 0..<maxSeconds {
            try Task.checkCancellation()
            if let txt = try? await cdp.evalString("document.body ? document.body.innerText : ''") {
                latest = txt
                if predicate(txt) { return txt }
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return latest
    }
}

// MARK: - Minimal Zero-Dependency Pure Swift Chrome DevTools Protocol Client

private final class CDPPageClient: @unchecked Sendable {
    private let ws: URLSessionWebSocketTask
    private var nextId: Int = 1

    init(wsURL: URL) {
        let task = URLSession.shared.webSocketTask(with: wsURL)
        task.maximumMessageSize = 16 * 1024 * 1024
        task.resume()
        self.ws = task
    }

    func close() {
        ws.cancel(with: .normalClosure, reason: nil)
    }

    @discardableResult
    func call(_ method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
        let callId = nextId
        nextId += 1
        let payload: [String: Any] = ["id": callId, "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard let str = String(data: data, encoding: .utf8) else { return [:] }

        return try await withThrowingTaskGroup(of: [String: Any].self) { group in
            group.addTask { [ws] in
                try await ws.send(.string(str))
                while true {
                    try Task.checkCancellation()
                    let message = try await ws.receive()
                    if case .string(let text) = message,
                       let respData = text.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
                       let respId = obj["id"] as? Int,
                       respId == callId {
                        return obj
                    }
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 15_000_000_000)
                throw BrowserEngineError.cdpTimeout(method)
            }
            let first = try await group.next() ?? [:]
            group.cancelAll()
            return first
        }
    }

    func navigate(_ url: String) async throws {
        _ = try await call("Page.navigate", params: ["url": url])
    }

    func evalString(_ expression: String) async throws -> String? {
        let resp = try await call("Runtime.evaluate", params: [
            "expression": expression,
            "returnByValue": true
        ])
        if let res = (resp["result"] as? [String: Any])?["result"] as? [String: Any],
           let val = res["value"] as? String {
            return val
        }
        return nil
    }
}
