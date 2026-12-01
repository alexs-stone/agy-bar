import AppKit
import SwiftUI

@main
struct RenderSmoke {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("agybar-render-\(UUID())")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let store = AccountStore(directory: output.appendingPathComponent("fixture-store"))
        _ = store.load()
        let account = GoogleAccountRecord(id: UUID(), alias: "Review account", email: "fixture@example.invalid",
            plan: "Free", billingAccountId: "FIXTURE", projectId: "", trialUpgraded: false,
            monthlyBenefitActionRequired: false, lastWebSyncAt: "12-02 09:00",
            credits: [CreditBucket(id: "unknown", kind: .gcpOtherCredit, label: "Promotional credit",
                remaining: 100, total: 100, currency: "XXX", expiresAt: "", note: "Scope not verified")], workloads: [])
        try store.save([account])
        let state = AppState(store: store, services: .offline, resetCache: .memoryOnly())
        state.accounts[0].syncIssues = ["GCP: page not verified; previous balance retained"]
        state.agyQuota = AntigravityQuotaSnapshot(fetchedAt: Date(), buckets: [
            QuotaBucket(id: "gemini-5h", groupName: "Gemini", name: "5h", window: "5h", remainingFraction: 0.6, resetTimeISO: "", descriptionText: ""),
            QuotaBucket(id: "gemini-weekly", groupName: "Gemini", name: "Weekly", window: "weekly", remainingFraction: 0.4, resetTimeISO: "", descriptionText: "")
        ], errorMessage: nil)
        state.colabLive = ColabLiveSnapshot(fetchedAt: Date(), email: "other@example.invalid", balanceCU: 125, usageRatePerHour: 0, activeAssignments: 0, errorMessage: nil)
        for skin in AppSkin.allCases {
            for language in AppLanguage.allCases {
                if CommandLine.arguments.count > 1,
                   CommandLine.arguments[1] != "\(skin.rawValue)-\(language.rawValue)" { continue }
                state.selectedSkin = skin
                state.language = language
                state.appearanceMode = .light
                let content = MenuBarPopoverView(state: state, webSync: state.webSync)
                    .frame(width: 428, height: 690)
                let hosting = NSHostingView(rootView: content)
                hosting.frame = NSRect(x: 0, y: 0, width: 428, height: 690)
                let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 428, height: 690),
                    styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = hosting
                window.orderFront(nil)
                window.setFrameOrigin(NSPoint(x: -10000, y: 0))
                try await Task.sleep(nanoseconds: 600_000_000)
                hosting.layoutSubtreeIfNeeded()
                guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { fatalError("No view bitmap") }
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                window.orderOut(nil)
                window.contentView = nil
                window.close()
                guard let data = bitmap.representation(using: .png, properties: [:]) else { fatalError("PNG encode failed") }
                let url = output.appendingPathComponent("\(skin.rawValue)-\(language.rawValue).png")
                try data.write(to: url)
                requireNonblank(bitmap)
                print(url.path)
            }
        }
        print("NATIVE VIEW RENDER SMOKE PASSED")
    }

    @MainActor static func requireNonblank(_ bitmap: NSBitmapImageRep) {
        var colors = Set<String>()
        for y in stride(from: bitmap.pixelsHigh / 4, to: bitmap.pixelsHigh * 3 / 4, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                colors.insert("\(Int(color.redComponent * 255)),\(Int(color.greenComponent * 255)),\(Int(color.blueComponent * 255))")
            }
        }
        precondition(colors.count > 30, "Rendered view is blank")
    }
}
