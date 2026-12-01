import Foundation

@main
struct StateTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agybar-state-tests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AccountStore(directory: root)
        let malformed = Data("{\"accounts\":[".utf8)
        try malformed.write(to: store.fileURL)
        let profile = root.appendingPathComponent("browser-profiles/\(UUID())")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let app = AppState(store: store, services: .offline, resetCache: .memoryOnly())
        require(app.storageError != nil, "bad JSON must enter read-only mode")
        app.addNewAccountAndLogin()
        require(app.accounts.isEmpty, "read-only state must not start account creation")
        do {
            try store.save([])
            fatalError("failed load must block every save")
        } catch {}
        try require(Data(contentsOf: store.fileURL) == malformed, "bad JSON must be preserved")
        require(FileManager.default.fileExists(atPath: profile.path), "profile must survive bad JSON")

        let validRoot = root.appendingPathComponent("valid")
        let validStore = AccountStore(directory: validRoot)
        _ = validStore.load()
        var account = fixtureAccount()
        try validStore.save([account])
        let state = AppState(store: validStore, services: .offline, resetCache: .memoryOnly())
        let initialTime = state.accounts[0].lastWebSyncAt
        state.applyWebSyncResult(WebSyncResult(
            detectedEmail: account.email, detectedBillingId: account.billingAccountId,
            detectedPlan: nil, detectedTrialUpgraded: nil,
            gcp: .failed("fixture timeout"), benefitsActionRequired: nil,
            flow: .failed("fixture timeout"), summaryMessage: "partial"
        ), for: account, requestID: state.beginAccountRequest(account.id))
        require(state.accounts[0].credits[0].remaining == 100, "failed source must keep prior balance")
        require(state.accounts[0].lastWebSyncAt == initialTime, "failure must not advance success time")
        require(state.accounts[0].syncIssues?.isEmpty == false, "failure must mark retained balance stale")
        state.applyWebSyncResult(WebSyncResult(
            detectedEmail: account.email, detectedBillingId: "UNVERIFIED-NEW-BILLING",
            detectedPlan: nil, detectedTrialUpgraded: nil, gcp: .success([]), benefitsActionRequired: nil,
            flow: .failed("offline"), summaryMessage: "ambiguous empty"
        ), for: account, requestID: state.beginAccountRequest(account.id))
        require(state.accounts[0].credits[0].remaining == 100, "ambiguous empty success must not clear GCP")
        require(state.accounts[0].billingAccountId == account.billingAccountId, "failed GCP must not reattribute billing")
        state.applyWebSyncResult(WebSyncResult(
            detectedEmail: account.email, detectedBillingId: account.billingAccountId,
            detectedPlan: nil, detectedTrialUpgraded: nil,
            gcp: .confirmedEmpty, benefitsActionRequired: nil,
            flow: .success((remaining: 0, resetDate: "")), summaryMessage: "complete"
        ), for: account, requestID: state.beginAccountRequest(account.id))
        require(!state.accounts[0].credits.contains(where: { $0.kind == .gcpFreeTrial }), "confirmed empty clears GCP")
        require(state.accounts[0].credits.first(where: { $0.kind == .aiCredits })?.remaining == 0, "Flow zero is success")

        account = state.accounts[0]
        let request = state.beginAccountRequest(account.id)
        state.deleteAccount(account.id)
        state.applyWebSyncResult(WebSyncResult(
            detectedEmail: account.email, detectedBillingId: account.billingAccountId,
            detectedPlan: nil, detectedTrialUpgraded: nil,
            gcp: .success([]), benefitsActionRequired: nil, flow: .failed("offline"), summaryMessage: "late"
        ), for: account, requestID: request)
        require(state.accounts.isEmpty, "late callback must not resurrect a deleted account")

        try await testStoreFailures(root)
        try testIdentityAndEmptyResults()
        try await testSourceIsolationAndDiscovery()
        await testSyncGenerations(root)
        try await testDeletionDuringSync(root)
        try await testPrayerRaces(root)
        try await testCancelledBrowserLaunch(root)
        print("STATE STORAGE, IDENTITY, SOURCE STATUS, CANCELLATION, DELETION AND PRAYER TESTS PASSED")
    }

    @MainActor static func testSourceIsolationAndDiscovery() async throws {
        enum Failure: Error { case network }
        let failure: SourceResult<Int> = try await SyncSourceReader.read { throw Failure.network }
        require(!failure.succeeded, "source network failure remains a partial result")
        do {
            let _: SourceResult<Int> = try await SyncSourceReader.read { throw BrowserEngineError.accountMismatch }
            fatalError("identity failure must abort the entire sync")
        } catch BrowserEngineError.accountMismatch {}
        do {
            let _: SourceResult<Int> = try await SyncSourceReader.read { throw CancellationError() }
            fatalError("cancellation must not become a successful source")
        } catch is CancellationError {}
        var visited: [String] = []
        let credit = fixtureAccount().credits[0]
        let discovered = try await BillingCreditDiscovery.read(ids: ["empty", "funded"], pinned: false) { id in
            visited.append(id)
            return id == "empty" ? .confirmedEmpty : .success([credit])
        }
        require(discovered.id == "funded" && visited == ["empty", "funded"], "unbound discovery must continue beyond empty candidate")
        visited.removeAll()
        let pinned = try await BillingCreditDiscovery.read(ids: ["empty", "funded"], pinned: true) { id in
            visited.append(id)
            return .confirmedEmpty
        }
        require(pinned.id == "empty" && visited == ["empty"], "bound billing must not borrow another account's credits")
        let ambiguous = try await BillingCreditDiscovery.read(ids: ["empty", "failed"], pinned: false) { id in
            id == "empty" ? .confirmedEmpty : .failed("timeout")
        }
        require(!ambiguous.result.succeeded && ambiguous.id == nil, "uncertain discovery must not pin an empty account")
    }

    @MainActor static func testCancelledBrowserLaunch(_ root: URL) async throws {
        let account = fixtureAccount()
        let profiles = root.appendingPathComponent("launch-profiles")
        let profile = profiles.appendingPathComponent(account.id.uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data("fake marker".utf8).write(to: profile.appendingPathComponent(".google_auth_verified"))
        let script = root.appendingPathComponent("stalled-browser")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/stalled-browser.sh")
        try FileManager.default.copyItem(at: fixture, to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let controller = AccountWebSyncController(profilesDirectory: profiles, browserExecutable: script.path)
        controller.startSync(for: account, forceInteractiveLogin: false, wipeSessionFirst: false,
            onCheckDuplicateEmail: { _ in nil }, onResolveDuplicateKeepExisting: { _ in },
            onLoginCancelledForNewAccount: {}, onComplete: { _ in fatalError("stalled browser completed") }, onError: { _ in })
        let pidFile = profile.appendingPathComponent("fixture.pid")
        await eventually("fixture process launched") { FileManager.default.fileExists(atPath: pidFile.path) }
        guard let pid = Int32(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else {
            controller.cancelSync(for: account.id)
            await controller.waitUntilIdle()
            fatalError("fixture did not publish a valid process ID")
        }
        controller.removeProfile(for: account.id)
        await controller.waitUntilIdle()
        let stillAlive = kill(pid, 0) == 0
        if stillAlive { kill(pid, SIGKILL) }
        require(!stillAlive, "profile cleanup must wait for actual browser termination after cancelled launch")
        require(!FileManager.default.fileExists(atPath: profile.path), "fixture profile removed after exit")
    }

    @MainActor static func testStoreFailures(_ root: URL) async throws {
        let store = AccountStore(directory: root.appendingPathComponent("external-change"))
        _ = store.load()
        let account = fixtureAccount()
        try store.save([account])
        let app = AppState(store: store, services: .offline, resetCache: .memoryOnly())
        let external = Data("user-edited-not-json".utf8)
        try external.write(to: store.fileURL)
        app.updateAccountPlan(account, plan: "Pro")
        require(app.storageError != nil, "save conflict must enter read-only mode")
        app.deleteAccount(account.id)
        try require(Data(contentsOf: store.fileURL) == external, "subsequent actions must not overwrite external edits")
        let futureStore = AccountStore(directory: root.appendingPathComponent("future-version"))
        try FileManager.default.createDirectory(at: futureStore.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(PersistentStoreFile(version: 999, updatedAt: "", accounts: [])).write(to: futureStore.fileURL)
        if case .failed = futureStore.load() {} else { fatalError("unknown store version must not be overwritten") }
        let legacy = root.appendingPathComponent("legacy")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let valid = try JSONEncoder().encode(PersistentStoreFile(version: 1, updatedAt: "", accounts: [account]))
        try valid.write(to: legacy.appendingPathComponent("accounts.json"))
        let migrated = AccountStore(directory: root.appendingPathComponent("migrated"), legacyDirectory: legacy)
        if case .loaded(let records) = migrated.load() { require(records.count == 1, "legacy account migration") }
        else { fatalError("legacy migration failed") }
        try require(Data(contentsOf: legacy.appendingPathComponent("accounts.json")) == valid, "migration preserves original")
    }

    @MainActor static func testIdentityAndEmptyResults() throws {
        for email: String? in [nil, "", "bad", "b@example.invalid"] {
            do {
                _ = try SyncIdentity.verifiedEmail(email, expected: "a@example.invalid")
                fatalError("unverified or mismatched identity accepted")
            } catch {}
        }
        try require(SyncIdentity.verifiedEmail("A.lice+tag@gmail.com", expected: "alice@gmail.com") == "A.lice+tag@gmail.com", "canonical identity match")
        require(AccountWebSyncController.confirmsEmptyCredits("No credits"), "explicit empty marker")
        require(!AccountWebSyncController.confirmsEmptyCredits(""), "blank is not empty proof")
        require(!AccountWebSyncController.confirmsEmptyCredits("Failed to load. No credits were fetched."), "error prose is not empty proof")
    }

    @MainActor static func testSyncGenerations(_ root: URL) async {
        let a = fixtureAccount()
        var b = fixtureAccount()
        b.email = "b@example.invalid"
        let gateA = Gate<WebSyncResult>()
        let gateB = Gate<WebSyncResult>()
        let controller = AccountWebSyncController(profilesDirectory: root.appendingPathComponent("generation-profiles")) { account in
            account.id == a.id ? await gateA.wait() : await gateB.wait()
        }
        var completions: [String] = []
        var errors: [String] = []
        func start(_ account: GoogleAccountRecord) {
            controller.startSync(for: account, forceInteractiveLogin: false, wipeSessionFirst: false,
                onCheckDuplicateEmail: { _ in nil }, onResolveDuplicateKeepExisting: { _ in },
                onLoginCancelledForNewAccount: {}, onComplete: { completions.append($0.detectedEmail ?? "") },
                onError: { errors.append($0) })
        }
        start(a)
        await eventually("first sync started") { gateA.waiting }
        start(b)
        require(controller.isSyncing, "replacement remains syncing while old job drains")
        gateA.resolve(result(a))
        await eventually("replacement started") { gateB.waiting }
        require(controller.isSyncing, "old defer must not clear new sync state")
        require(completions.isEmpty, "cancelled result must not publish")
        gateB.resolve(result(b))
        await eventually("replacement completed") { !controller.isSyncing }
        require(completions == [b.email] && errors.isEmpty, "only current completion is delivered")
    }

    @MainActor static func testDeletionDuringSync(_ root: URL) async throws {
        let store = AccountStore(directory: root.appendingPathComponent("deletion"))
        _ = store.load()
        let account = fixtureAccount()
        try store.save([account])
        let gate = Gate<WebSyncResult>()
        let controller = AccountWebSyncController(profilesDirectory: store.directory.appendingPathComponent("browser-profiles")) { _ in await gate.wait() }
        let state = AppState(store: store, services: .offline, resetCache: .memoryOnly(), webSync: controller)
        state.syncAccountViaWeb(account)
        await eventually("delete sync started") { gate.waiting }
        state.deleteAccount(account.id)
        gate.resolve(result(account))
        await controller.waitUntilIdle()
        require(state.accounts.isEmpty, "actual controller callback must not resurrect deleted account")
        let decoded = try JSONDecoder().decode(PersistentStoreFile.self, from: Data(contentsOf: store.fileURL))
        require(decoded.accounts.isEmpty, "deleted account stays deleted on disk")
    }

    @MainActor static func testPrayerRaces(_ root: URL) async throws {
        for outcome in [PrayerSubmitOutcome.accepted(newCount: 101, countryCode: "US", topCountries: []), .failed, .rateLimited] {
            let gate = Gate<PrayerSubmitOutcome>()
            var services = AppServices.offline
            services.prayer = { _, _ in await gate.wait() }
            let cache = GlobalResetCacheStore.memoryOnly()
            let state = AppState(store: AccountStore(directory: root.appendingPathComponent("prayer-\(UUID())")), services: services, resetCache: cache)
            state.applyResetSnapshot(reset("round-a", count: 100))
            state.submitGlobalPrayer()
            await eventually("prayer pending") { gate.waiting }
            state.applyResetSnapshot(reset("round-b", count: 5))
            gate.resolve(outcome)
            await eventually("prayer returned") { !state.isSubmittingPrayer }
            require(state.globalReset?.prayerCount == 5, "old round response/rollback must not change new count")
            require(cache.loadCachedSnapshot()?.prayerCount == 5, "old response must not pollute cache")
            require(state.localPrayerCountThisRound == 0, "old response must not increment new local count")
        }
        let gate = Gate<PrayerSubmitOutcome>()
        var services = AppServices.offline
        services.prayer = { _, _ in await gate.wait() }
        let state = AppState(store: AccountStore(directory: root.appendingPathComponent("same-round")), services: services, resetCache: .memoryOnly())
        state.applyResetSnapshot(reset("round-a", count: 100))
        state.submitGlobalPrayer()
        await eventually("same-round request pending") { gate.waiting }
        state.applyResetSnapshot(reset("round-a", count: 150))
        gate.resolve(.accepted(newCount: 101, countryCode: nil, topCountries: []))
        await eventually("same-round response returned") { !state.isSubmittingPrayer }
        require(state.globalReset?.prayerCount == 150, "slow response must not overwrite newer same-round snapshot")
        require(state.localPrayerCountThisRound == 1, "accepted same-round prayer must retain local bookkeeping")

        let getGate = Gate<GlobalResetSnapshot?>()
        var reverseServices = AppServices.offline
        reverseServices.reset = { await getGate.wait() }
        reverseServices.prayer = { _, _ in .accepted(newCount: 101, countryCode: nil, topCountries: []) }
        let reverse = AppState(store: AccountStore(directory: root.appendingPathComponent("late-get")), services: reverseServices, resetCache: .memoryOnly())
        reverse.applyResetSnapshot(reset("round-a", count: 100))
        reverse.refreshGlobalReset()
        await eventually("old GET pending") { getGate.waiting }
        reverse.submitGlobalPrayer()
        await eventually("prayer accepted before GET") { !reverse.isSubmittingPrayer && reverse.globalReset?.prayerCount == 101 }
        getGate.resolve(reset("round-a", count: 100))
        await eventually("old GET finished") { !reverse.isRefreshingGlobalReset }
        require(reverse.globalReset?.prayerCount == 101, "old GET must not overwrite accepted prayer")

        let firstAttempt = Gate<PrayerSubmitOutcome>()
        let retry = Gate<PrayerSubmitOutcome>()
        var ids: [String] = []
        var retryServices = AppServices.offline
        retryServices.prayer = { id, _ in
            ids.append(id)
            return ids.count == 1 ? await firstAttempt.wait() : await retry.wait()
        }
        let retryState = AppState(store: AccountStore(directory: root.appendingPathComponent("prayer-retry")), services: retryServices, resetCache: .memoryOnly())
        retryState.applyResetSnapshot(reset("round-a", count: 100))
        retryState.submitGlobalPrayer()
        await eventually("first attempt pending") { firstAttempt.waiting }
        retryState.applyResetSnapshot(reset("round-a", count: 150))
        firstAttempt.resolve(.failed)
        await eventually("failed attempt returned") { !retryState.isSubmittingPrayer }
        retryState.submitGlobalPrayer()
        await eventually("retry pending") { retry.waiting }
        require(ids.count == 2 && ids[0] == ids[1], "same-round refresh must retain retry idempotency key")
        retry.resolve(.accepted(newCount: 151, countryCode: nil, topCountries: []))
        await eventually("retry accepted") { !retryState.isSubmittingPrayer }
        require(retryState.localPrayerCountThisRound == 1, "only acknowledged prayer counts locally")

        let oldRoundGET = Gate<GlobalResetSnapshot?>()
        let newRoundGET = Gate<GlobalResetSnapshot?>()
        var refreshCount = 0
        var newRoundServices = AppServices.offline
        newRoundServices.reset = {
            refreshCount += 1
            return refreshCount == 1 ? await oldRoundGET.wait() : await newRoundGET.wait()
        }
        newRoundServices.prayer = { _, _ in .newResetArrived }
        let newRoundState = AppState(store: AccountStore(directory: root.appendingPathComponent("queued-refresh")), services: newRoundServices, resetCache: .memoryOnly())
        newRoundState.applyResetSnapshot(reset("old-round", count: 100))
        newRoundState.refreshGlobalReset()
        await eventually("old round GET pending") { oldRoundGET.waiting }
        newRoundState.submitGlobalPrayer()
        await eventually("server signalled new round") { !newRoundState.isSubmittingPrayer }
        oldRoundGET.resolve(reset("old-round", count: 100))
        await eventually("follow-up refresh started") { newRoundGET.waiting }
        newRoundGET.resolve(reset("new-round", count: 5))
        await eventually("new round applied") { !newRoundState.isRefreshingGlobalReset }
        require(newRoundState.globalReset?.prayerEventId == "new-round", "new-reset refresh must survive an older in-flight GET")

        let coalescedGET = Gate<GlobalResetSnapshot?>()
        let oldEvent = GlobalResetEvent(id: "seen", announcedAt: "2026-12-01T00:00:00Z",
            sourceUrl: "", text: "", author: "fixture", models: [], verified: true)
        var newEvent = oldEvent
        newEvent.id = "fresh"
        newEvent.announcedAt = "2026-12-02T00:00:00Z"
        var freshSnapshot = reset("fresh", count: 0)
        freshSnapshot.events = [newEvent, oldEvent]
        let coalescedCache = GlobalResetCacheStore.memoryOnly()
        coalescedCache.saveLastSeenEvent(oldEvent)
        var gets = 0
        var quotaRefreshes = 0
        var coalescedServices = AppServices.offline
        coalescedServices.reset = {
            gets += 1
            return gets == 1 ? await coalescedGET.wait() : freshSnapshot
        }
        coalescedServices.quota = {
            quotaRefreshes += 1
            return await AppServices.offline.quota()
        }
        let coalesced = AppState(store: AccountStore(directory: root.appendingPathComponent("coalesced-trigger")),
            services: coalescedServices, resetCache: coalescedCache)
        coalesced.chimeEnabled = false
        coalesced.refreshGlobalReset(triggerCLIRefreshOnNew: false)
        await eventually("non-triggering GET pending") { coalescedGET.waiting }
        coalesced.refreshGlobalReset(triggerCLIRefreshOnNew: true)
        coalescedGET.resolve(freshSnapshot)
        await eventually("coalesced GET drained") { gets >= 2 && !coalesced.isRefreshingGlobalReset && !coalesced.isRefreshingCLI }
        require(quotaRefreshes == 1, "queued trigger must refresh CLI even if first GET already marks event seen")
    }

    static func reset(_ id: String, count: Int) -> GlobalResetSnapshot {
        GlobalResetSnapshot(fetchedAt: Date(), events: [], prayerEventId: id, prayerCount: count,
                            totalRegions: 0, topCountries: [], dailyUsed: 0)
    }

    static func result(_ account: GoogleAccountRecord) -> WebSyncResult {
        WebSyncResult(detectedEmail: account.email, detectedBillingId: account.billingAccountId,
            detectedPlan: nil, detectedTrialUpgraded: nil, gcp: .success(account.credits),
            benefitsActionRequired: false, flow: .success((0, "")), summaryMessage: "fixture")
    }

    @MainActor static func eventually(_ message: String, _ predicate: () -> Bool) async {
        for _ in 0..<3000 {
            if predicate() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        fatalError("Timed out: \(message)")
    }

    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) rethrows {
        if try !value() { fatalError(message) }
    }

    static func fixtureAccount() -> GoogleAccountRecord {
        GoogleAccountRecord(id: UUID(), alias: "fixture", email: "a@example.invalid", plan: "Free",
            billingAccountId: "TEST", projectId: "", trialUpgraded: false,
            monthlyBenefitActionRequired: false, lastWebSyncAt: "old success",
            credits: [CreditBucket(id: "trial", kind: .gcpFreeTrial, label: "trial", remaining: 100,
                total: 100, expiresAt: "", note: "")], workloads: [])
    }
}

@MainActor
private final class Gate<Value> {
    private var continuation: CheckedContinuation<Value, Never>?
    var waiting: Bool { continuation != nil }
    func wait() async -> Value {
        await withCheckedContinuation { continuation = $0 }
    }
    func resolve(_ value: Value) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: value)
    }
}
