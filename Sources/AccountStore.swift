import Foundation

enum AccountLoadResult {
    case loaded([GoogleAccountRecord])
    case missing
    case failed(Error)
}

enum AccountStoreError: LocalizedError {
    case readOnly
    case changedOnDisk
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .readOnly: return "Account storage is read-only after a load/save failure. Repair the file and restart."
        case .changedOnDisk: return "Account storage changed on disk. Restart to load it before making changes."
        case .unsupportedVersion(let version): return "Unsupported account storage version: \(version)."
        }
    }
}

final class AccountStore {
    let directory: URL
    private let legacyDirectory: URL?
    private var expectedData: Data?
    private(set) var isWritable = false
    var fileURL: URL { directory.appendingPathComponent("accounts.json") }

    init(directory: URL = LocalStore.supportDir, legacyDirectory: URL? = nil) {
        self.directory = directory
        self.legacyDirectory = legacyDirectory
    }

    func load() -> AccountLoadResult {
        isWritable = false
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: fileURL.path), let legacyDirectory {
                let oldFile = legacyDirectory.appendingPathComponent("accounts.json")
                if fm.fileExists(atPath: oldFile.path) {
                    let data = try Data(contentsOf: oldFile)
                    _ = try decode(data)
                    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                    let oldProfiles = legacyDirectory.appendingPathComponent("browser-profiles")
                    let newProfiles = directory.appendingPathComponent("browser-profiles")
                    if fm.fileExists(atPath: oldProfiles.path), !fm.fileExists(atPath: newProfiles.path) {
                        try fm.copyItem(at: oldProfiles, to: newProfiles)
                    }
                    try data.write(to: fileURL, options: .atomic)
                }
            }
            guard fm.fileExists(atPath: fileURL.path) else {
                expectedData = nil
                isWritable = true
                return .missing
            }
            let data = try Data(contentsOf: fileURL)
            let file = try decode(data)
            expectedData = data
            isWritable = true
            return .loaded(file.accounts)
        } catch {
            // A separate recovery copy is best effort; the original is never overwritten here.
            let backup = directory.appendingPathComponent("accounts.recovery-\(UUID()).json")
            try? fm.copyItem(at: fileURL, to: backup)
            return .failed(error)
        }
    }

    private func decode(_ data: Data) throws -> PersistentStoreFile {
        let decoded = try JSONDecoder().decode(PersistentStoreFile.self, from: data)
        guard decoded.version == 1 else { throw AccountStoreError.unsupportedVersion(decoded.version) }
        return decoded
    }

    func save(_ accounts: [GoogleAccountRecord]) throws {
        guard isWritable else { throw AccountStoreError.readOnly }
        do {
            let exists = FileManager.default.fileExists(atPath: fileURL.path)
            let current = exists ? try Data(contentsOf: fileURL) : nil
            guard current == expectedData else { throw AccountStoreError.changedOnDisk }
            let file = PersistentStoreFile(version: 1, updatedAt: ISO8601DateFormatter().string(from: Date()), accounts: accounts)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(file)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let expectedData {
                try expectedData.write(to: directory.appendingPathComponent("accounts.last-good.json"), options: .atomic)
            }
            try data.write(to: fileURL, options: .atomic)
            expectedData = data
        } catch {
            isWritable = false
            throw error
        }
    }
}

struct AppServices {
    var quota: () async -> AntigravityQuotaSnapshot = LocalCLIProbe.fetchAntigravityQuota
    var colab: () async -> ColabLiveSnapshot = LocalCLIProbe.fetchColabStatus
    var reset: () async -> GlobalResetSnapshot? = GlobalResetService.fetchLatestSnapshot
    var prayer: (String, String) async -> PrayerSubmitOutcome = GlobalResetService.submitPrayer

    static var offline: AppServices {
        AppServices(
            quota: { AntigravityQuotaSnapshot(fetchedAt: Date(), buckets: [], errorMessage: "offline") },
            colab: { ColabLiveSnapshot(fetchedAt: Date(), email: nil, balanceCU: nil, usageRatePerHour: 0, activeAssignments: 0, errorMessage: "offline") },
            reset: { nil }, prayer: { _, _ in .failed }
        )
    }
}
