import Foundation

@MainActor
enum SyncSourceReader {
    static func read<Value>(_ operation: () async throws -> SourceResult<Value>) async throws -> SourceResult<Value> {
        do {
            try Task.checkCancellation()
            let value = try await operation()
            try Task.checkCancellation()
            return value
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            if let browserError = error as? BrowserEngineError {
                switch browserError {
                case .accountMismatch, .unverifiedIdentity, .sessionNeedsInteractiveLogin: throw error
                default: break
                }
            }
            return .failed(error.localizedDescription)
        }
    }
}

@MainActor
enum BillingCreditDiscovery {
    static func read(
        ids: [String], pinned: Bool,
        fetch: (String) async throws -> SourceResult<[CreditBucket]>
    ) async throws -> (id: String?, result: SourceResult<[CreditBucket]>) {
        var emptyIDs: [String] = []
        var failure = "No verified billing result"
        let candidates = pinned ? Array(ids.prefix(1)) : ids
        for id in candidates {
            let result = try await SyncSourceReader.read { try await fetch(id) }
            switch result {
            case .success(let credits) where !credits.isEmpty: return (id, result)
            case .confirmedEmpty:
                if pinned { return (id, .confirmedEmpty) }
                emptyIDs.append(id)
            case .failed(let reason): failure = reason
            case .success: failure = "Empty response was not confirmed"
            }
        }
        if !candidates.isEmpty, emptyIDs.count == candidates.count {
            return (emptyIDs.first, .confirmedEmpty)
        }
        return (nil, .failed(failure))
    }
}
