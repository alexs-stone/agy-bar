import Foundation

// MARK: - Global Antigravity Extra Reset & Community Prayer Models (antigravityreset.com)

struct GlobalResetEvent: Codable, Equatable, Identifiable {
    var id: String
    var announcedAt: String
    var sourceUrl: String
    var text: String
    var author: String
    var models: [String]
    var verified: Bool

    var announcedDate: Date? {
        Parsers.parseISODate(announcedAt)
    }

    func modelsBadge(_ lang: AppLanguage) -> String {
        let cleaned = models
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if cleaned.isEmpty {
            return L10n.tr(lang, zh: "全模型", en: "All Models")
        }
        return cleaned.joined(separator: " · ")
    }

    var compactExcerpt: String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return normalized
    }

    func formattedLocalTimestamp(_ lang: AppLanguage, timeZone: TimeZone = .current) -> String {
        guard let d = announcedDate else { return "" }
        let df = DateFormatter()
        df.locale = Locale(identifier: lang == .zh ? "zh_CN" : "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = lang == .zh ? "MM-dd HH:mm" : "MMM d, HH:mm"
        return df.string(from: d)
    }
}

struct GlobalPrayerCountry: Codable, Equatable, Identifiable {
    var country: String
    var count: Int

    var id: String { country }

    var flagEmoji: String {
        GlobalResetParser.flagEmoji(forCountryCode: country)
    }
}

struct GlobalResetSnapshot: Codable, Equatable {
    var fetchedAt: Date
    var events: [GlobalResetEvent]
    var prayerEventId: String
    var prayerCount: Int
    var totalRegions: Int
    var topCountries: [GlobalPrayerCountry]
    var dailyUsed: Int

    var latestEvent: GlobalResetEvent? {
        events.first
    }

    var recordedCount: Int {
        events.count
    }

    /// Elapsed days between the two most recent verified resets (e.g. 5.0d).
    var lastIntervalDays: Double? {
        guard events.count >= 2,
              let d0 = events[0].announcedDate,
              let d1 = events[1].announcedDate else {
            return nil
        }
        let days = max(0, d0.timeIntervalSince(d1) / 86400.0)
        return (days * 10).rounded() / 10
    }

    /// Mean elapsed days across all consecutive pairs of recorded resets (e.g. 6.5d).
    var avgIntervalDays: Double? {
        let dates = events.compactMap(\.announcedDate).sorted(by: >)
        guard dates.count >= 2 else { return nil }
        var sum = 0.0
        var pairs = 0
        for i in 0..<(dates.count - 1) {
            let diff = dates[i].timeIntervalSince(dates[i + 1]) / 86400.0
            if diff >= 0 {
                sum += diff
                pairs += 1
            }
        }
        guard pairs > 0 else { return nil }
        return ((sum / Double(pairs)) * 10).rounded() / 10
    }

    func elapsedSeconds(now: Date = Date()) -> TimeInterval? {
        guard let latest = latestEvent?.announcedDate else { return nil }
        return max(0, now.timeIntervalSince(latest))
    }

    func elapsedDays(now: Date = Date()) -> Double? {
        guard let sec = elapsedSeconds(now: now) else { return nil }
        return sec / 86400.0
    }

    /// Ultra-concise elapsed label for the single-line strip.
    func elapsedShortText(now: Date = Date(), lang: AppLanguage) -> String {
        guard let sec = elapsedSeconds(now: now) else {
            return L10n.tr(lang, zh: "未知", en: "--")
        }
        if sec < 3600 {
            let mins = max(1, Int(sec / 60))
            if mins <= 15 {
                return L10n.tr(lang, zh: "刚刚!", en: "Just now!")
            }
            return L10n.tr(lang, zh: "\(mins)m前", en: "\(mins)m ago")
        }
        if sec < 86400 {
            let hrs = Int(sec / 3600)
            return L10n.tr(lang, zh: "\(hrs)h前", en: "\(hrs)h ago")
        }
        let days = sec / 86400.0
        return L10n.tr(
            lang,
            zh: String(format: "%.1fd前", days),
            en: String(format: "%.1fd ago", days)
        )
    }

    /// Progress of current elapsed time relative to historical average interval (0.04 ... 1.0).
    func cycleProgressFraction(now: Date = Date()) -> Double {
        guard let days = elapsedDays(now: now) else { return 0.06 }
        let avg = max(1.0, avgIntervalDays ?? 6.5)
        return min(1.0, max(0.05, days / avg))
    }

    /// True when elapsed time has reached >= 80% of historical average reset interval.
    func isResetWindowHot(now: Date = Date()) -> Bool {
        guard let days = elapsedDays(now: now) else { return false }
        let avg = max(1.0, avgIntervalDays ?? 6.5)
        return days >= avg * 0.80
    }
}

enum PrayerSubmitOutcome: Equatable {
    case accepted(newCount: Int, countryCode: String?, topCountries: [GlobalPrayerCountry])
    case dailyLimitReached(currentCount: Int)
    case newResetArrived
    case rateLimited
    case failed
}

// MARK: - Pure Parsers & Cache Persistence

enum GlobalResetParser {

    static func flagEmoji(forCountryCode raw: String) -> String {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 2 else { return "" }
        let scalars = code.unicodeScalars
        guard scalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else { return "" }
        var out = String.UnicodeScalarView()
        for s in scalars {
            if let regional = UnicodeScalar(127397 + s.value) {
                out.append(regional)
            }
        }
        return String(out)
    }

    static func parseSnapshot(
        stateData: Data,
        prayersData: Data?,
        now: Date = Date()
    ) -> GlobalResetSnapshot? {
        guard let stateObj = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
              let rawEvents = stateObj["events"] as? [[String: Any]] else {
            return nil
        }

        var parsedEvents: [GlobalResetEvent] = []
        for item in rawEvents {
            guard let id = item["id"] as? String, !id.isEmpty,
                  let announcedAt = item["announcedAt"] as? String, !announcedAt.isEmpty else {
                continue
            }
            let verified = (item["verified"] as? Bool) ?? true
            if !verified { continue }
            let sourceUrl = (item["sourceUrl"] as? String) ?? "https://antigravityreset.com/"
            let text = (item["text"] as? String) ?? ""
            let author = (item["author"] as? String) ?? "_mohansolo"
            let models = (item["models"] as? [String]) ?? []
            parsedEvents.append(GlobalResetEvent(
                id: id,
                announcedAt: announcedAt,
                sourceUrl: sourceUrl,
                text: text,
                author: author,
                models: models,
                verified: verified
            ))
        }

        parsedEvents.sort { ($0.announcedDate ?? .distantPast) > ($1.announcedDate ?? .distantPast) }
        guard !parsedEvents.isEmpty else { return nil }

        var prayerEventId = parsedEvents[0].id
        var prayerCount = 0
        var totalRegions = 0
        var topCountries: [GlobalPrayerCountry] = []
        var dailyUsed = 0

        if let pData = prayersData,
           let pObj = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
            if let eid = pObj["eventId"] as? String, !eid.isEmpty {
                prayerEventId = eid
            }
            if let cnt = pObj["count"] as? Int {
                prayerCount = max(0, cnt)
            } else if let cntNum = pObj["count"] as? NSNumber {
                prayerCount = max(0, cntNum.intValue)
            }
            if let used = pObj["dailyUsed"] as? Int {
                dailyUsed = max(0, used)
            }
            if let rawCountries = pObj["countries"] as? [[String: Any]] {
                var valid: [GlobalPrayerCountry] = []
                for c in rawCountries {
                    guard let code = c["country"] as? String, code.count == 2 else { continue }
                    let cCount = (c["count"] as? Int) ?? (c["count"] as? NSNumber)?.intValue ?? 0
                    if cCount > 0 {
                        valid.append(GlobalPrayerCountry(country: code.uppercased(), count: cCount))
                    }
                }
                valid.sort { $0.count > $1.count }
                totalRegions = valid.count
                topCountries = Array(valid.prefix(5))
            }
        }

        return GlobalResetSnapshot(
            fetchedAt: now,
            events: parsedEvents,
            prayerEventId: prayerEventId,
            prayerCount: prayerCount,
            totalRegions: totalRegions,
            topCountries: topCountries,
            dailyUsed: dailyUsed
        )
    }

    /// Detects a brand-new verified global reset event without false-triggering on first launch.
    /// - Parameters:
    ///   - previousSeenEventId: Stored event ID from prior refresh (`nil` on initial install).
    ///   - previousSeenDate: Optional stored timestamp of prior seen event.
    ///   - current: Newly fetched snapshot.
    static func detectNewGlobalReset(
        previousSeenEventId: String?,
        previousSeenDate: Date? = nil,
        current: GlobalResetSnapshot
    ) -> GlobalResetEvent? {
        guard let prevId = previousSeenEventId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prevId.isEmpty,
              let latest = current.latestEvent else {
            return nil
        }
        guard latest.id != prevId else { return nil }
        if let prevDate = previousSeenDate, let newDate = latest.announcedDate {
            guard newDate > prevDate else { return nil }
        }
        return latest
    }
}

final class GlobalResetCacheStore {
    static let shared = GlobalResetCacheStore(directory: LocalStore.supportDir, defaults: .standard)
    private let directory: URL?
    private let defaults: UserDefaults?
    private var memorySnapshot: GlobalResetSnapshot?
    private var memoryEvent: GlobalResetEvent?
    private var memoryCounts: [String: Int] = [:]

    init(directory: URL?, defaults: UserDefaults?) {
        self.directory = directory
        self.defaults = defaults
    }

    static func memoryOnly() -> GlobalResetCacheStore {
        GlobalResetCacheStore(directory: nil, defaults: nil)
    }
    private static let cacheFileName = "global_reset_cache.json"
    private static let lastSeenEventKey = "AgyBar.lastSeenGlobalResetEventId"
    private static let lastSeenEventISOKey = "AgyBar.lastSeenGlobalResetEventISO"
    private static let localPrayersPrefix = "AgyBar.localPrayers."

    private var cacheURL: URL? {
        directory?.appendingPathComponent(Self.cacheFileName)
    }

    func loadCachedSnapshot() -> GlobalResetSnapshot? {
        guard let cacheURL else { return memorySnapshot }
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(GlobalResetSnapshot.self, from: data)
    }

    func saveCachedSnapshot(_ snapshot: GlobalResetSnapshot) {
        memorySnapshot = snapshot
        guard let directory, let cacheURL else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    func loadLastSeenEvent() -> (id: String?, date: Date?) {
        guard let defaults else { return (memoryEvent?.id, memoryEvent?.announcedDate) }
        let id = defaults.string(forKey: Self.lastSeenEventKey)
        let iso = defaults.string(forKey: Self.lastSeenEventISOKey) ?? ""
        return (id, Parsers.parseISODate(iso))
    }

    func saveLastSeenEvent(_ event: GlobalResetEvent) {
        memoryEvent = event
        defaults?.set(event.id, forKey: Self.lastSeenEventKey)
        defaults?.set(event.announcedAt, forKey: Self.lastSeenEventISOKey)
    }

    func localPrayerCount(for eventId: String) -> Int {
        guard !eventId.isEmpty else { return 0 }
        return defaults?.integer(forKey: Self.localPrayersPrefix + eventId) ?? memoryCounts[eventId, default: 0]
    }

    func incrementLocalPrayerCount(for eventId: String) -> Int {
        guard !eventId.isEmpty else { return 0 }
        let next = localPrayerCount(for: eventId) + 1
        memoryCounts[eventId] = next
        defaults?.set(next, forKey: Self.localPrayersPrefix + eventId)
        return next
    }
}

// MARK: - Lightweight Resilient HTTP Client (Persistent HTTP/2 + Visitor Cookie)

enum GlobalResetService {
    static let trackerHomeURL = "https://antigravityreset.com/"
    static let originHeaderValue = "https://antigravityreset.com"
    static let refererHeaderValue = "https://antigravityreset.com/"
    private static let stateEndpoint = URL(string: "https://antigravityreset.com/api/state")!
    private static let prayersEndpoint = URL(string: "https://antigravityreset.com/api/prayers")!

    /// Shared URLSession keeps HTTP/2 TLS connections warm and persists `agy_prayer_visitor`
    /// in app-scoped `HTTPCookieStorage.shared` across GET and POST calls.
    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.timeoutIntervalForRequest = 15.0
        config.timeoutIntervalForResource = 20.0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    static func hasVisitorCookie(in storage: HTTPCookieStorage = .shared) -> Bool {
        let cookies = storage.cookies(for: prayersEndpoint) ?? []
        return cookies.contains { $0.name == "agy_prayer_visitor" && !$0.value.isEmpty }
    }

    static func sharePrayerTweetURL() -> URL? {
        var comps = URLComponents(string: "https://x.com/intent/tweet")
        comps?.queryItems = [
            URLQueryItem(
                name: "text",
                value: "@_mohansolo Thanks for the Antigravity reset! I was about to fix the bug myself. That was a close one. 🙏\n\n@Agy_Reset"
            ),
            URLQueryItem(name: "url", value: "https://antigravityreset.com/")
        ]
        return comps?.url
    }

    static func fetchLatestSnapshot() async -> GlobalResetSnapshot? {
        async let stateTask = fetchData(from: stateEndpoint, session: sharedSession)
        async let prayersTask = fetchData(from: prayersEndpoint, session: sharedSession)
        let (stateData, prayersData) = await (stateTask, prayersTask)

        guard let sData = stateData else { return nil }
        return GlobalResetParser.parseSnapshot(stateData: sData, prayersData: prayersData)
    }

    static func submitPrayer(requestId: String, eventId: String) async -> PrayerSubmitOutcome {
        guard !eventId.isEmpty else { return .failed }

        // Ensure signed `agy_prayer_visitor` cookie has been issued by GET /api/prayers
        if !hasVisitorCookie() {
            _ = await fetchData(from: prayersEndpoint, session: sharedSession)
        }

        var req = URLRequest(url: prayersEndpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(originHeaderValue, forHTTPHeaderField: "Origin")
        req.setValue(refererHeaderValue, forHTTPHeaderField: "Referer")

        let payload: [String: String] = [
            "id": requestId,
            "eventId": eventId
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, resp) = try await sharedSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return .failed }
            switch http.statusCode {
            case 200...299:
                guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    return .failed
                }
                guard let count = obj["count"] as? Int, count >= 0,
                      let accepted = obj["accepted"] as? Bool else { return .failed }
                let country = obj["country"] as? String
                var top: [GlobalPrayerCountry] = []
                if let rawCountries = obj["countries"] as? [[String: Any]] {
                    var parsed: [GlobalPrayerCountry] = []
                    for c in rawCountries {
                        guard let code = c["country"] as? String, code.count == 2 else { continue }
                        let cnt = (c["count"] as? Int) ?? (c["count"] as? NSNumber)?.intValue ?? 0
                        if cnt > 0 {
                            parsed.append(GlobalPrayerCountry(country: code.uppercased(), count: cnt))
                        }
                    }
                    parsed.sort { $0.count > $1.count }
                    top = Array(parsed.prefix(5))
                }
                if accepted {
                    return .accepted(newCount: count, countryCode: country, topCountries: top)
                } else {
                    return .dailyLimitReached(currentCount: count)
                }
            case 409:
                return .newResetArrived
            case 429:
                return .rateLimited
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    private static func fetchData(from url: URL, session: URLSession) async -> Data? {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }
}
