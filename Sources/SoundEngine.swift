import AppKit
import Foundation

// MARK: - Quota Reset System Glass Sound Engine

@MainActor
final class QuotaSoundPlayer {
    static let shared = QuotaSoundPlayer()
    private static let enabledKey = "AgyBar.glassSoundEnabled"
    static let systemGlassPath = "/System/Library/Sounds/Glass.aiff"

    private var activeSound: NSSound?

    private init() {}

    static func loadEnabled() -> Bool {
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func saveEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    static func canLoadSystemGlass() -> Bool {
        if NSSound(named: NSSound.Name("Glass")) != nil {
            return true
        }
        return FileManager.default.fileExists(atPath: systemGlassPath)
    }

    func playSystemGlass() {
        activeSound?.stop()
        if let named = NSSound(named: NSSound.Name("Glass"))?.copy() as? NSSound {
            named.volume = 0.75
            activeSound = named
            named.play()
        } else if let fileSound = NSSound(contentsOfFile: Self.systemGlassPath, byReference: true) {
            fileSound.volume = 0.75
            activeSound = fileSound
            fileSound.play()
        } else {
            NSSound.beep()
        }
    }
}
