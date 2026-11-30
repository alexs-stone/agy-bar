import AppKit
import Foundation
import SwiftUI
import WebKit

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

@MainActor
final class AccountWebSyncController: NSObject, ObservableObject, WKNavigationDelegate, NSWindowDelegate {
    @Published var statusText: String = "准备就绪"
    @Published var isSyncing: Bool = false
    @Published var needsUserLogin: Bool = false
    @Published var duplicateBannerText: String? = nil

    private var window: NSWindow?
    private var webView: WKWebView?
    private var currentAccount: GoogleAccountRecord?
    private var onComplete: ((WebSyncResult) -> Void)?
    private var onCheckDuplicateEmail: ((String) -> GoogleAccountRecord?)?
    private var onResolveDuplicateKeepExisting: ((GoogleAccountRecord) -> Void)?
    private var onWindowClosedWithoutCompletion: (() -> Void)?

    private var syncTask: Task<Void, Never>?
    private var loginWatchTask: Task<Void, Never>?
    private var didFinishSuccessfully: Bool = false
    private var isClosingProgrammatically: Bool = false

    func openLoginAndSync(
        for account: GoogleAccountRecord,
        autoStartSync: Bool,
        wipeSessionFirst: Bool = false,
        onCheckDuplicateEmail: @escaping (String) -> GoogleAccountRecord?,
        onResolveDuplicateKeepExisting: @escaping (GoogleAccountRecord) -> Void,
        onWindowClosedWithoutCompletion: @escaping () -> Void,
        onComplete: @escaping (WebSyncResult) -> Void
    ) {
        syncTask?.cancel()
        loginWatchTask?.cancel()

        // Close any previously open sync window cleanly without triggering cancel callback for the new session
        if let existingWin = self.window {
            isClosingProgrammatically = true
            existingWin.close()
            self.window = nil
            isClosingProgrammatically = false
        }

        self.currentAccount = account
        self.onCheckDuplicateEmail = onCheckDuplicateEmail
        self.onResolveDuplicateKeepExisting = onResolveDuplicateKeepExisting
        self.onWindowClosedWithoutCompletion = onWindowClosedWithoutCompletion
        self.onComplete = onComplete
        self.didFinishSuccessfully = false
        self.duplicateBannerText = nil
        self.needsUserLogin = !autoStartSync
        self.isSyncing = false

        let store = WKWebsiteDataStore(forIdentifier: account.id)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        wv.navigationDelegate = self
        self.webView = wv

        let hostView = NSHostingView(
            rootView: WebSyncWindowView(
                controller: self,
                accountAlias: account.alias,
                webView: wv
            )
        )
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Google Credits Bar — 账号登录与同步 (\(account.alias))"
        win.contentView = hostView
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)

        if wipeSessionFirst {
            Task { @MainActor in
                await clearWebViewSession(wv)
                beginInteractiveLogin(wv)
            }
        } else if autoStartSync {
            runAutoSyncPipeline()
        } else {
            beginInteractiveLogin(wv)
        }
    }

    func switchGoogleAccountAndRelogin() {
        guard let wv = webView else { return }
        syncTask?.cancel()
        loginWatchTask?.cancel()
        isSyncing = false
        duplicateBannerText = nil
        Task { @MainActor in
            statusText = "正在清空当前隔离盒登录态，准备切换新 Google 账号..."
            await clearWebViewSession(wv)
            beginInteractiveLogin(wv)
        }
    }

    private func beginInteractiveLogin(_ wv: WKWebView) {
        needsUserLogin = true
        isSyncing = false
        statusText = "请登录 Google 账号（独立隔离盒，不碰主浏览器 Cookie），登录成功后将自动检测并抓数"
        if let url = URL(string: "https://myaccount.google.com/email") {
            wv.load(URLRequest(url: url))
        }
        startLoginCompletionWatcher(wv)
    }

    private func startLoginCompletionWatcher(_ wv: WKWebView) {
        loginWatchTask?.cancel()
        loginWatchTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled || isSyncing { return }
                let href = wv.url?.absoluteString ?? ""
                if !wv.isLoading,
                   !href.isEmpty,
                   !isGoogleAuthURL(href),
                   (href.contains("myaccount.google.com") || href.contains("console.cloud.google.com")) {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    let afterHref = wv.url?.absoluteString ?? ""
                    if !isGoogleAuthURL(afterHref) && !isSyncing {
                        runAutoSyncPipeline()
                        return
                    }
                }
            }
        }
    }

    func runAutoSyncPipeline() {
        guard let account = currentAccount, let wv = webView else { return }
        loginWatchTask?.cancel()
        syncTask?.cancel()
        duplicateBannerText = nil
        isSyncing = true
        needsUserLogin = false

        syncTask = Task { @MainActor in
            var detectedEmail: String? = account.email.isEmpty ? nil : account.email
            var detectedBillingId: String? = account.billingAccountId.isEmpty ? nil : account.billingAccountId
            var detectedPlan: String? = nil
            var detectedTrialUpgraded: Bool? = nil
            var foundCredits: [CreditBucket] = []
            var benefitsAction: Bool? = nil
            var flowResult: (Double, String)? = nil

            // Step 0: Verify signed-in Google email immediately & guard against duplicate accounts
            statusText = "0/3 正在核验当前登录的 Google 账号身份..."
            let curHref = wv.url?.absoluteString ?? ""
            if !curHref.contains("myaccount.google.com/email") {
                if let url = URL(string: "https://myaccount.google.com/email") {
                    wv.load(URLRequest(url: url))
                }
            }

            let identityReady = await waitForNonLoginPage(wv, expectedHostSubstring: "myaccount.google.com", maxSeconds: 15)
            if !identityReady {
                isSyncing = false
                needsUserLogin = true
                statusText = "请先在下方登录 Google 账号（登录完成后会自动开始同步）"
                startLoginCompletionWatcher(wv)
                return
            }

            if let liveEmail = await pollSignedInEmail(wv, maxSeconds: 6) {
                detectedEmail = liveEmail
            }

            // Immediate duplicate check BEFORE spending 25s loading GCP/Benefits/Flow!
            if let email = detectedEmail, let dup = onCheckDuplicateEmail?(email) {
                handleDuplicateAccountDetected(email: email, existing: dup)
                return
            }

            // Step 1: GCP Billing Account & Credits
            let billingTarget = detectedBillingId.map { "https://console.cloud.google.com/billing/\($0)/credits/all" }
                ?? "https://console.cloud.google.com/billing"
            statusText = "1/3 正在打开 GCP Billing 读取赠金余额..."
            if let url = URL(string: billingTarget) {
                wv.load(URLRequest(url: url))
            }

            if await waitForNonLoginPage(wv, expectedHostSubstring: "console.cloud.google.com", maxSeconds: 20) {
                // Poll up to 15s for Angular SPA to render Billing ID (or confirm no billing account)
                let meta = await pollConsoleMeta(wv, maxSeconds: 15)
                if let em = meta.email, !em.isEmpty, detectedEmail == nil {
                    detectedEmail = em
                    if let dup = onCheckDuplicateEmail?(em) {
                        handleDuplicateAccountDetected(email: em, existing: dup)
                        return
                    }
                }
                if let bid = meta.billingId, !bid.isEmpty {
                    detectedBillingId = bid
                }
                if let upg = meta.trialUpgraded {
                    detectedTrialUpgraded = upg
                }

                // Navigate to /credits/all if we have a Billing Account ID
                let currentBillingHref = wv.url?.absoluteString ?? ""
                if let bid = detectedBillingId {
                    if !currentBillingHref.contains("/credits") {
                        statusText = "1/3 已识别结算号 \(bid)，正在读取 Credits 明细表..."
                        if let creditsURL = URL(string: "https://console.cloud.google.com/billing/\(bid)/credits/all") {
                            wv.load(URLRequest(url: creditsURL))
                            _ = await waitForNonLoginPage(wv, expectedHostSubstring: "console.cloud.google.com", maxSeconds: 18)
                        }
                    }

                    let creditsPayload = await pollGCPCreditsTableText(wv, maxSeconds: 18)
                    foundCredits = Parsers.parseGCPCreditsText(creditsPayload)
                }
            }

            // Step 2: Google Developer Program Benefits
            statusText = "2/3 正在检查 Developer Program 月度赠金与订阅档位..."
            if let benURL = URL(string: "https://me.developers.google.com/benefits") {
                wv.load(URLRequest(url: benURL))
                if await waitForNonLoginPage(wv, expectedHostSubstring: "developers.google.com", maxSeconds: 14) {
                    let benText = await pollPageText(wv, maxSeconds: 12) { text in
                        text.localizedCaseInsensitiveContains("Gen AI") ||
                        text.localizedCaseInsensitiveContains("Monthly Google Skills") ||
                        text.localizedCaseInsensitiveContains("No benefits")
                    }
                    if !benText.isEmpty {
                        let parsedBen = Parsers.parseBenefitsPage(benText)
                        benefitsAction = parsedBen.actionRequired
                        if let p = parsedBen.detectedPlan {
                            detectedPlan = p
                        }
                    }
                }
            }

            // Step 3: Google Flow AI Credits (opens Account details dialog to read exact balance & reset date)
            statusText = "3/3 正在检查 Google Flow 月度积分..."
            if let flowURL = URL(string: "https://flow.google.com/") {
                wv.load(URLRequest(url: flowURL))
                if await waitForNonLoginPage(wv, expectedHostSubstring: "google", maxSeconds: 14) {
                    let flowText = await inspectFlowCreditsText(wv, maxSeconds: 10)
                    if let parsedFlow = Parsers.parseFlowCreditsFromText(flowText) {
                        flowResult = parsedFlow
                    }
                    if detectedEmail == nil, let em = extractEmailFromRawText(flowText) {
                        detectedEmail = em
                    }
                }
            }

            // Final safety duplicate check in case email was only discovered in Step 1/3
            if let email = detectedEmail, let dup = onCheckDuplicateEmail?(email) {
                handleDuplicateAccountDetected(email: email, existing: dup)
                return
            }

            var parts: [String] = []
            if let em = detectedEmail { parts.append(em) }
            parts.append("GCP 赠金 \(foundCredits.count) 笔")
            if let fl = flowResult { parts.append("Flow \(Int(fl.0)) CR") }
            if benefitsAction == true { parts.append("⚠️ 本月赠金待领取") }
            let summary = "同步完成：" + parts.joined(separator: " · ")

            statusText = "✅ \(summary)"
            isSyncing = false
            didFinishSuccessfully = true

            let result = WebSyncResult(
                detectedEmail: detectedEmail,
                detectedBillingId: detectedBillingId,
                detectedPlan: detectedPlan,
                detectedTrialUpgraded: detectedTrialUpgraded,
                gcpCredits: foundCredits,
                benefitsActionRequired: benefitsAction,
                flowCredits: flowResult,
                summaryMessage: summary
            )
            onComplete?(result)
        }
    }

    private func handleDuplicateAccountDetected(email: String, existing: GoogleAccountRecord) {
        isSyncing = false
        needsUserLogin = true
        let msg = "该 Google 账号（\(email)）已在「\(existing.alias)」中添加过，无需重复登录！"
        duplicateBannerText = msg
        statusText = "⚠️ \(msg)"

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "检测到重复的 Google 账号"
        alert.informativeText = "你当前登录的 \(email) 已经存在于账号「\(existing.alias)」中。\n\n• 想添加第二个不同账号：点「换其他账号重新登录」，会自动清空当前窗口 Cookie。\n• 不需要第二个账号：点「切回已有账号并移除重复项」。"
        alert.addButton(withTitle: "换其他账号重新登录")
        alert.addButton(withTitle: "切回「\(existing.alias)」并移除重复项")

        let handleChoice: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                self.switchGoogleAccountAndRelogin()
            } else {
                self.didFinishSuccessfully = true
                self.onResolveDuplicateKeepExisting?(existing)
                self.closeWindow()
            }
        }

        if let win = self.window {
            alert.beginSheetModal(for: win, completionHandler: handleChoice)
        } else {
            let resp = alert.runModal()
            handleChoice(resp)
        }
    }

    func closeWindow() {
        syncTask?.cancel()
        loginWatchTask?.cancel()
        isSyncing = false
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        syncTask?.cancel()
        loginWatchTask?.cancel()
        isSyncing = false
        if !isClosingProgrammatically && !didFinishSuccessfully {
            onWindowClosedWithoutCompletion?()
        }
    }

    // MARK: - Private Session & DOM Inspection Helpers

    private func clearWebViewSession(_ wv: WKWebView) async {
        let store = wv.configuration.websiteDataStore
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { continuation in
            store.removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    private func isGoogleAuthURL(_ urlStr: String) -> Bool {
        let lower = urlStr.lowercased()
        return lower.contains("accounts.google.com") ||
               lower.contains("accounts.youtube.com") ||
               lower.contains("/signin") ||
               lower.contains("/servicelogin") ||
               lower.contains("consent.google.com") ||
               lower.contains("gds.google.com")
    }

    private func waitForNonLoginPage(_ wv: WKWebView, expectedHostSubstring: String, maxSeconds: Int) async -> Bool {
        for _ in 0..<(maxSeconds * 2) {
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 500_000_000)
            let urlStr = wv.url?.absoluteString ?? ""
            if urlStr.isEmpty || urlStr == "about:blank" { continue }

            if isGoogleAuthURL(urlStr) {
                // Wait briefly in case automatic SSO redirect is in flight
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                let after = wv.url?.absoluteString ?? ""
                if isGoogleAuthURL(after) || after.isEmpty {
                    return false
                }
            }

            if !wv.isLoading && urlStr.lowercased().contains(expectedHostSubstring.lowercased()) {
                try? await Task.sleep(nanoseconds: 900_000_000)
                let settled = wv.url?.absoluteString ?? ""
                if !isGoogleAuthURL(settled) {
                    return true
                }
            }
        }
        let finalURL = wv.url?.absoluteString ?? ""
        return !finalURL.isEmpty &&
               finalURL != "about:blank" &&
               !isGoogleAuthURL(finalURL) &&
               finalURL.lowercased().contains(expectedHostSubstring.lowercased())
    }

    private func pollSignedInEmail(_ wv: WKWebView, maxSeconds: Int) async -> String? {
        let js = """
        (() => {
          const emailRe = /\\b([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,})\\b/;
          // 1. Google WIZ_global_data authenticated primary email ("oPEP7c")
          const html = document.documentElement ? document.documentElement.innerHTML : '';
          const wiz = html.match(/"oPEP7c"\\s*:\\s*"([^"@]+@[^"]+)"/);
          if (wiz && wiz[1]) return wiz[1];

          // 2. Account switcher aria-label or data-email (including open shadow roots)
          const roots = [document];
          document.querySelectorAll('*').forEach(el => { if (el.shadowRoot) roots.push(el.shadowRoot); });
          for (const r of roots) {
            for (const el of r.querySelectorAll('[data-email], [aria-label*="@"]')) {
              const raw = el.getAttribute('data-email') || el.getAttribute('aria-label') || '';
              const m = raw.match(emailRe);
              if (m && m[1]) return m[1];
            }
          }

          // 3. On myaccount.google.com/email, visible main content displays primary Google Account email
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
            if Task.isCancelled { return nil }
            if let em = await evalString(wv, js: js), !em.isEmpty, em.contains("@") {
                return em.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return nil
    }

    private func pollConsoleMeta(_ wv: WKWebView, maxSeconds: Int) async -> (email: String?, billingId: String?, trialUpgraded: Bool?) {
        let js = """
        (() => {
          const roots = [document];
          document.querySelectorAll('*').forEach(el => { if (el.shadowRoot) roots.push(el.shadowRoot); });

          const href = location.href || '';
          const idRe = /\\b([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})\\b/;
          let billingId = '';
          const mUrl = href.match(/\\/billing\\/([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})/);
          if (mUrl) billingId = mUrl[1];

          if (!billingId) {
            for (const r of roots) {
              for (const a of r.querySelectorAll('a[href*="/billing/"]')) {
                const m = (a.getAttribute('href') || '').match(/\\/billing\\/([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})/);
                if (m) { billingId = m[1]; break; }
              }
              if (billingId) break;
            }
          }

          const bodyText = document.body ? document.body.innerText : '';
          if (!billingId) {
            const mTxt = bodyText.match(idRe);
            if (mTxt) billingId = mTxt[1];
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

          const noBilling = /No billing accounts|Create account|Start free|Try for free|还没有结算账号/i.test(bodyText);
          let trialState = '';
          if (/You are not billed during your Free Trial|Free Trial status/i.test(bodyText)) {
            trialState = 'trial';
          } else if (billingId && /Account type\\s*Paid|Paid account/i.test(bodyText)) {
            trialState = 'paid';
          }

          return JSON.stringify({ email, billingId, noBilling: noBilling ? '1' : '0', trialState });
        })()
        """
        var lastEmail: String? = nil
        var lastBid: String? = nil
        var lastUpgraded: Bool? = nil

        for _ in 0..<maxSeconds {
            if Task.isCancelled { break }
            if let raw = await evalString(wv, js: js),
               let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                if let em = obj["email"], !em.isEmpty { lastEmail = em }
                if let bid = obj["billingId"], !bid.isEmpty { lastBid = bid }
                if obj["trialState"] == "trial" { lastUpgraded = false }
                if obj["trialState"] == "paid" { lastUpgraded = true }

                if lastBid != nil || obj["noBilling"] == "1" {
                    return (lastEmail, lastBid, lastUpgraded)
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return (lastEmail, lastBid, lastUpgraded)
    }

    private func pollGCPCreditsTableText(_ wv: WKWebView, maxSeconds: Int) async -> String {
        let js = """
        (() => {
          const roots = [document];
          document.querySelectorAll('*').forEach(el => { if (el.shadowRoot) roots.push(el.shadowRoot); });

          const rows = [];
          for (const r of roots) {
            for (const tr of r.querySelectorAll('tbody tr, [role="row"]')) {
              const txt = (tr.innerText || '').trim();
              if (txt.includes('$') && !tr.querySelector('th, [role="columnheader"]')) {
                rows.push(txt);
              }
            }
          }
          if (rows.length > 0) {
            return rows.join('\\n---ROW---\\n');
          }
          return document.body ? document.body.innerText : '';
        })()
        """
        var latest = ""
        for _ in 0..<maxSeconds {
            if Task.isCancelled { break }
            if let txt = await evalString(wv, js: js) {
                latest = txt
                if txt.contains("---ROW---") || (
                    txt.contains("$") && (
                        txt.localizedCaseInsensitiveContains("Welcome credit") ||
                        txt.localizedCaseInsensitiveContains("Developer Program") ||
                        txt.localizedCaseInsensitiveContains("CREDIT_TYPE") ||
                        txt.localizedCaseInsensitiveContains("Promotional")
                    )
                ) {
                    return txt
                }
                if txt.localizedCaseInsensitiveContains("No credits") || txt.contains("0 – 0 of 0") {
                    return txt
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return latest
    }

    private func inspectFlowCreditsText(_ wv: WKWebView, maxSeconds: Int) async -> String {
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
        let closeDialogJS = """
        (() => {
          const dlg = document.querySelector('[role="dialog"]');
          if (!dlg) return '';
          const btns = Array.from(dlg.querySelectorAll('button'));
          for (const b of btns) {
            const l = (b.getAttribute('aria-label') || b.innerText || '').toLowerCase();
            if (l.includes('close') || l.includes('关闭')) { b.click(); return 'closed'; }
          }
          document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
          return 'esc';
        })()
        """

        var openedDialog = false
        var latest = ""
        for _ in 0..<maxSeconds {
            if Task.isCancelled { break }
            if !openedDialog {
                if let res = await evalString(wv, js: clickAccountJS), res == "clicked" {
                    openedDialog = true
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                }
            }
            if let txt = await evalString(wv, js: readDialogAndBodyJS) {
                latest = txt
                if Parsers.parseFlowCreditsFromText(txt) != nil {
                    if openedDialog { _ = await evalString(wv, js: closeDialogJS) }
                    return txt
                }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        if openedDialog { _ = await evalString(wv, js: closeDialogJS) }
        return latest
    }

    private func pollPageText(_ wv: WKWebView, maxSeconds: Int, predicate: (String) -> Bool) async -> String {
        var latest = ""
        for _ in 0..<maxSeconds {
            if Task.isCancelled { break }
            if let txt = await evalString(wv, js: "document.body ? document.body.innerText : ''") {
                latest = txt
                if predicate(txt) { return txt }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return latest
    }

    private func extractEmailFromRawText(_ text: String) -> String? {
        Parsers.firstCapture(in: text, pattern: #"\b([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})\b"#)
    }

    private func evalString(_ wv: WKWebView, js: String) async -> String? {
        await withCheckedContinuation { continuation in
            wv.evaluateJavaScript(js) { res, _ in
                continuation.resume(returning: res as? String)
            }
        }
    }
}

struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct WebSyncWindowView: View {
    @ObservedObject var controller: AccountWebSyncController
    let accountAlias: String
    let webView: WKWebView

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if controller.isSyncing {
                    ProgressView().controlSize(.small)
                } else if controller.duplicateBannerText != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                } else {
                    Image(systemName: controller.needsUserLogin ? "person.badge.key.fill" : "checkmark.circle.fill")
                        .foregroundStyle(controller.needsUserLogin ? .orange : .green)
                }

                Text(controller.statusText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(controller.duplicateBannerText != nil ? .red : .primary)
                    .lineLimit(2)

                Spacer()

                if controller.duplicateBannerText != nil {
                    Button("🔄 清空重登其他账号") {
                        controller.switchGoogleAccountAndRelogin()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                }

                Button("⚡ 开始自动抓数") {
                    controller.runAutoSyncPipeline()
                }
                .buttonStyle(.borderedProminent)
                .disabled(controller.isSyncing)

                Button("关闭") {
                    controller.closeWindow()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)

            Divider()

            WebViewContainer(webView: webView)
        }
    }
}
