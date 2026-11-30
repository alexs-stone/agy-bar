import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let state = AppState()
    private var cancellables = Set<AnyCancellable>()
    private var refreshTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = AgyMenuBarIconRenderer.makeTemplateIcon(quotaFraction: nil)
            button.image?.accessibilityDescription = "Agy Bar"
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover(_:))
            button.target = self
            updateStatusButton()
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 416, height: 625)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(state: state, webSync: state.webSync)
        )

        Publishers.Merge4(
            state.$accounts.map { _ in () },
            state.$agyQuota.map { _ in () },
            state.$colabLive.map { _ in () },
            state.webSync.$shortMenuBarStatus.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.updateStatusButton()
        }
        .store(in: &cancellables)

        state.refreshLocalCLIs()

        // Auto-refresh local CLIs (Antigravity + Colab) every 5 minutes
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.state.refreshLocalCLIs()
            }
        }

        // Open popover briefly on initial launch so the user immediately sees the menu bar app
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.showPopover()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.webSync.terminateActiveBrowserImmediately()
    }

    private func updateStatusButton() {
        let img = AgyMenuBarIconRenderer.makeTemplateIcon(quotaFraction: state.agyQuota?.geminiWeekly?.remainingFraction)
        img.accessibilityDescription = "Agy Bar"
        statusItem.button?.image = img
        statusItem.button?.title = " \(state.menuBarTitle)"
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }
}

@main
struct AgyBarEntry {
    static func main() {
        // Ensure single menu bar instance if user double-clicks AgyBar.app again
        let myPid = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: "com.agybar.app")
            .filter { $0.processIdentifier != myPid }
        if let existing = others.first {
            existing.activate()
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
