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
            button.image = AgyMenuBarIconRenderer.makeTemplateIcon(skin: state.selectedSkin)
            button.image?.accessibilityDescription = "Agy Bar"
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover(_:))
            button.target = self
            updateStatusButton()
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 428, height: 690)
        popover.behavior = .transient
        popover.appearance = state.appearanceMode.nsAppearance
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(state: state, webSync: state.webSync)
        )

        Publishers.MergeMany([
            state.$accounts.map { _ in () }.eraseToAnyPublisher(),
            state.$agyQuota.map { _ in () }.eraseToAnyPublisher(),
            state.$colabLive.map { _ in () }.eraseToAnyPublisher(),
            state.$selectedSkin.map { _ in () }.eraseToAnyPublisher(),
            state.webSync.$shortMenuBarStatus.map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.updateStatusButton()
        }
        .store(in: &cancellables)

        state.$appearanceMode
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                self?.popover.appearance = mode.nsAppearance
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
        let img = AgyMenuBarIconRenderer.makeTemplateIcon(
            skin: state.selectedSkin,
            quota5h: state.agyQuota?.geminiFiveHour?.remainingFraction,
            quotaWeekly: state.agyQuota?.geminiWeekly?.remainingFraction
        )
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
