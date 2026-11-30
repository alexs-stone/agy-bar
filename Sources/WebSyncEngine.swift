import AppKit
import Foundation
import SwiftUI
import WebKit

struct WebSyncResult {
    var detectedEmail: String?
    var detectedBillingId: String?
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

    private var window: NSWindow?
    private var webView: WKWebView?
    private var currentAccount: GoogleAccountRecord?
    private var onComplete: ((WebSyncResult) -> Void)?
    private var syncTask: Task<Void, Never>?

    func openLoginAndSync(for account: GoogleAccountRecord, autoStartSync: Bool, onComplete: @escaping (WebSyncResult) -> Void) {
        syncTask?.cancel()
        self.currentAccount = account
        self.onComplete = onComplete
        self.needsUserLogin = false
        self.isSyncing = false

        let config = WKWebViewConfiguration()
        // Native macOS 14+ per-account completely isolated cookie & website storage container
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: account.id)
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        wv.navigationDelegate = self
        self.webView = wv

        let hostView = NSHostingView(rootView: WebSyncWindowView(controller: self, accountAlias: account.alias, webView: wv))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Google Credits Bar — 账号同步 (\(account.alias))"
        win.contentView = hostView
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)

        if autoStartSync {
            runAutoSyncPipeline()
        } else {
            needsUserLogin = true
            statusText = "请登录 Google 账号（独立隔离盒，不碰主浏览器 Cookie），登录完成后点「⚡ 开始自动抓数」"
            if let url = URL(string: "https://console.cloud.google.com/billing") {
                wv.load(URLRequest(url: url))
            }
        }
    }

    func runAutoSyncPipeline() {
        guard let account = currentAccount, let wv = webView else { return }
        syncTask?.cancel()
        isSyncing = true
        needsUserLogin = false

        syncTask = Task { @MainActor in
            var detectedEmail: String? = account.email.isEmpty ? nil : account.email
            var detectedBillingId: String? = account.billingAccountId.isEmpty ? nil : account.billingAccountId
            var foundCredits: [CreditBucket] = []
            var benefitsAction: Bool? = nil
            var flowResult: (Double, String)? = nil

            // Step 1: GCP Billing Credits
            let billingTarget = detectedBillingId.map { "https://console.cloud.google.com/billing/\($0)/credits/all" }
                ?? "https://console.cloud.google.com/billing"
            statusText = "1/3 正在打开 GCP Billing 检查赠金余额..."
            if let url = URL(string: billingTarget) {
                wv.load(URLRequest(url: url))
            }

            let billingReady = await waitForNonLoginPage(wv, maxSeconds: 20)
            if !billingReady {
                isSyncing = false
                needsUserLogin = true
                statusText = "检测到需要登录 Google（仅首次需要，之后永久记住），请在下方完成后点「⚡ 开始自动抓数」"
                return
            }

            // Try extracting email & billing ID from console page
            if let meta = await extractConsoleMeta(wv) {
                if let em = meta.email, !em.isEmpty { detectedEmail = em }
                if let bid = meta.billingId, !bid.isEmpty { detectedBillingId = bid }
            }

            // If we landed on /billing overview instead of /credits/all, jump directly to /credits/all
            let currentHref = wv.url?.absoluteString ?? ""
            if !currentHref.contains("/credits"), let bid = detectedBillingId {
                statusText = "1/3 已识别结算账号 \(bid)，正在进入 Credits 明细页..."
                if let creditsURL = URL(string: "https://console.cloud.google.com/billing/\(bid)/credits/all") {
                    wv.load(URLRequest(url: creditsURL))
                    _ = await waitForNonLoginPage(wv, maxSeconds: 18)
                }
            }

            // Poll DOM innerText up to 16s for dollar amounts / credit rows
            let creditsText = await pollPageText(wv, maxSeconds: 16) { text in
                text.contains("$") && (
                    text.localizedCaseInsensitiveContains("Welcome credit") ||
                    text.localizedCaseInsensitiveContains("Developer Program") ||
                    text.localizedCaseInsensitiveContains("Available") ||
                    text.localizedCaseInsensitiveContains("CREDIT_TYPE")
                )
            }
            foundCredits = Parsers.parseGCPCreditsText(creditsText)

            // Step 2: Google Developer Program Benefits
            statusText = "2/3 正在检查 Developer Program 本月 $100 赠金领取状态..."
            if let benURL = URL(string: "https://me.developers.google.com/benefits") {
                wv.load(URLRequest(url: benURL))
                if await waitForNonLoginPage(wv, maxSeconds: 14) {
                    let benText = await pollPageText(wv, maxSeconds: 10) { text in
                        text.localizedCaseInsensitiveContains("Gen AI") ||
                        text.localizedCaseInsensitiveContains("credits") ||
                        text.localizedCaseInsensitiveContains("Benefits")
                    }
                    if !benText.isEmpty {
                        benefitsAction = Parsers.parseBenefitsActionRequired(benText)
                    }
                }
            }

            // Step 3: Google Flow AI Credits
            statusText = "3/3 正在检查 Google Flow 剩余积分..."
            if let flowURL = URL(string: "https://flow.google.com/") {
                wv.load(URLRequest(url: flowURL))
                if await waitForNonLoginPage(wv, maxSeconds: 14) {
                    let flowText = await pollPageText(wv, maxSeconds: 10) { text in
                        Parsers.parseFlowCreditsFromText(text) != nil
                    }
                    flowResult = Parsers.parseFlowCreditsFromText(flowText)
                }
            }

            let summary = "同步完成：识别 GCP 赠金 \(foundCredits.count) 笔" +
                (flowResult != nil ? " · Flow \(Int(flowResult!.0)) 积分" : "") +
                (benefitsAction == true ? " · ⚠️ 本月赠金待领取" : "")

            statusText = "✅ \(summary)"
            isSyncing = false

            let result = WebSyncResult(
                detectedEmail: detectedEmail,
                detectedBillingId: detectedBillingId,
                gcpCredits: foundCredits,
                benefitsActionRequired: benefitsAction,
                flowCredits: flowResult,
                summaryMessage: summary
            )
            onComplete?(result)
        }
    }

    func closeWindow() {
        syncTask?.cancel()
        isSyncing = false
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        syncTask?.cancel()
        isSyncing = false
    }

    // MARK: - Private DOM Waiting & Inspection Helpers

    private func waitForNonLoginPage(_ wv: WKWebView, maxSeconds: Int) async -> Bool {
        for _ in 0..<(maxSeconds * 2) {
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 500_000_000)
            let urlStr = wv.url?.absoluteString ?? ""
            if urlStr.contains("accounts.google.com") || urlStr.contains("signin") {
                // Wait briefly in case SSO redirects automatically
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                let after = wv.url?.absoluteString ?? ""
                if after.contains("accounts.google.com") || after.contains("signin") {
                    return false
                }
            }
            if !wv.isLoading && !urlStr.isEmpty && urlStr != "about:blank" {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                return true
            }
        }
        return !(wv.url?.absoluteString ?? "").contains("accounts.google.com")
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

    private func extractConsoleMeta(_ wv: WKWebView) async -> (email: String?, billingId: String?)? {
        let js = """
        (() => {
          const href = location.href || '';
          const mUrl = href.match(/\\/billing\\/([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})/);
          let billingId = mUrl ? mUrl[1] : '';
          if (!billingId) {
            const links = Array.from(document.querySelectorAll('a[href*="/billing/"]'));
            for (const a of links) {
              const m = (a.getAttribute('href') || '').match(/\\/billing\\/([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})/);
              if (m) { billingId = m[1]; break; }
            }
          }
          if (!billingId && document.body) {
            const mTxt = document.body.innerText.match(/\\b([A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6})\\b/);
            if (mTxt) billingId = mTxt[1];
          }
          let email = '';
          const acctBtns = Array.from(document.querySelectorAll('[aria-label*="@"]'));
          for (const el of acctBtns) {
            const m = (el.getAttribute('aria-label') || '').match(/([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,})/);
            if (m) { email = m[1]; break; }
          }
          return JSON.stringify({ email, billingId });
        })()
        """
        guard let raw = await evalString(wv, js: js),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return nil
        }
        return (obj["email"], obj["billingId"])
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
                } else {
                    Image(systemName: controller.needsUserLogin ? "person.badge.key.fill" : "checkmark.circle.fill")
                        .foregroundStyle(controller.needsUserLogin ? .orange : .green)
                }
                Text(controller.statusText)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(2)
                Spacer()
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
