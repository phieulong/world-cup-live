import Foundation

/// TheSportsDB free API. League 4429 = FIFA World Cup. Key "3" = public free tier.
///
/// The free key is heavily constrained:
///   • ~30 requests/minute, hard 2 req/sec — bursts of parallel calls trigger 429,
///   • every endpoint returns only a *subset* (~10) of results, and different
///     endpoints return *different* subsets. No single day/round endpoint lists
///     the full card (e.g. `eventsday` for 2026-06-14 omits Netherlands–Japan).
///
/// The only reliable way to get complete coverage is to gather matches **per team**
/// (`eventslast` + `eventsnext`) and union them, deduped by event id. So this actor:
///   • serializes all requests with ≥`minSpacing` (≤ ~30/min) + 429 backoff,
///   • keeps one event store keyed by idEvent — sources only ever add/update,
///     so a match never disappears once seen,
///   • caches team name → id so repeated syncs stay cheap.
actor WorldCupAPI {
    static let shared = WorldCupAPI()

    private let leagueID = "4429"
    private let key = "3"
    private var base: String { "https://www.thesportsdb.com/api/v1/json/\(key)" }
    private let minSpacing: TimeInterval = 2.0   // respect ~30 req/min sustained

    private var events: [String: Match] = [:]        // idEvent -> match
    private var teamID: [String: String] = [:]       // team name -> idTeam
    private var timelines: [String: MatchTimeline] = [:]  // idEvent -> goals/cards/subs
    private var ofScorers: [String: OFScorers] = [:] // teamPairKey -> full scorer list (openfootball)
    private var ofFixtures: [OFFixture] = []          // full tournament structure (standings + bracket)
    private var lastRequestAt: Date?
    private var loadedFromDisk = false

    // openfootball: static public-domain JSON with complete goal scorers. Different
    // host → outside TheSportsDB's throttle/budget; one GET fetches the whole tournament.
    private let openFootballURL = "https://raw.githubusercontent.com/openfootball/worldcup.json/master/2026/worldcup.json"

    // MARK: Disk cache — survive relaunch without hitting the rate-limited API.

    private static let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WorldCupLive", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("store.json")
    }()

    private struct DiskCache: Codable {
        var events: [String: Match]
        var teamID: [String: String]
        var timelines: [String: MatchTimeline]?   // optional: tolerate older caches
        var ofScorers: [String: OFScorers]?       // optional: openfootball overlay
        var ofFixtures: [OFFixture]?              // optional: full tournament structure
    }

    /// Load the persisted store. Called once before the first network sync so the
    /// UI can render instantly from the last session's data.
    func loadCache() -> [Match] {
        guard !loadedFromDisk else { return snapshot() }
        loadedFromDisk = true
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let cache = try? JSONDecoder().decode(DiskCache.self, from: data) else {
            return []
        }
        events = cache.events
        teamID = cache.teamID
        timelines = cache.timelines ?? [:]
        ofScorers = cache.ofScorers ?? [:]
        ofFixtures = cache.ofFixtures ?? []
        return snapshot()
    }

    /// Cached timelines, for the Store to publish alongside matches.
    func allTimelines() -> [String: MatchTimeline] { timelines }

    /// Cached openfootball scorers, indexed by teamPairKey.
    func allOFScorers() -> [String: OFScorers] { ofScorers }

    /// Cached openfootball fixtures (standings + bracket source).
    func allOFFixtures() -> [OFFixture] { ofFixtures }

    private func saveCache() {
        let cache = DiskCache(events: events, teamID: teamID, timelines: timelines,
                              ofScorers: ofScorers, ofFixtures: ofFixtures)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: Self.cacheURL, options: .atomic)
    }

    let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    func dateStrings(daysBack: Int, daysForward: Int) -> [String] {
        let cal = Calendar(identifier: .gregorian)
        let today = Date()
        var out: [String] = []
        for offset in -daysBack...daysForward {
            if let d = cal.date(byAdding: .day, value: offset, to: today) {
                out.append(fmt.string(from: d))
            }
        }
        return out
    }

    // MARK: Public sync steps (Store applies the snapshot after each)

    /// Quick: refresh the given days via `eventsday`. Cheap; used for live scores.
    func syncDays(_ days: [String]) async -> [Match] {
        var changed = false
        for d in days {
            if let matches = await fetchDay(d) {
                for m in matches { events[m.id] = m; changed = true }
            }
        }
        if changed { saveCache() }
        return snapshot()
    }

    /// Names of teams worth enriching, derived from the event store itself.
    ///
    /// Coverage is *learned*, not hard-coded: once any match is known, its two teams
    /// are enriched, whose `eventsnext`/`eventslast` reveal their opponents, which
    /// snowballs to the whole bracket. The static `seed` is used ONLY at cold start
    /// (empty store, no disk cache) to bootstrap that snowball.
    ///
    /// Knockout handling — a team is enriched when it has a live/upcoming match, OR
    /// its most recent match finished within `recentWindow`. This keeps polling a
    /// team that just *won* a knockout tie (all matches finished, next-round fixture
    /// not yet published) until its new match appears, while a team that was
    /// *eliminated* drops off once the grace window lapses. Teams already long-done
    /// (group exits, earlier-round losers, the champion after the final) are skipped
    /// so their unchanging results never burn the rate-limited budget.
    func knownTeams() -> [String] {
        // Derive from discovered events; fall back to the seed only on a cold store.
        var set: Set<String>
        if events.isEmpty {
            set = Set(Self.seed)
        } else {
            set = []
            for m in events.values { set.insert(m.home); set.insert(m.away) }
        }

        func matches(of team: String) -> [Match] {
            events.values.filter { $0.home == team || $0.away == team }
        }

        let now = Date()
        // Keep polling a team for this long after its last match, to catch the
        // next-round fixture an advancing team earns before it's published.
        let recentWindow: TimeInterval = 2 * 24 * 3600

        set = set.filter { team in
            let ms = matches(of: team)
            if ms.isEmpty { return true }                                   // seed team, cold start
            if ms.contains(where: { $0.state != .finished }) { return true } // live/upcoming
            let lastKick = ms.compactMap { $0.kickoff }.max() ?? .distantPast
            return now.timeIntervalSince(lastKick) < recentWindow           // recently active → may advance
        }

        // Enrich teams playing soonest first so today's/recent matches fill in
        // quickly, instead of waiting for an alphabetical walk to reach them.
        func priority(_ team: String) -> TimeInterval {
            let times = matches(of: team)
                .compactMap { $0.kickoff?.timeIntervalSince(now) }
                .map { abs($0) }
            return times.min() ?? .greatestFiniteMagnitude
        }
        return set.sorted { priority($0) < priority($1) }
    }

    /// Cold-start bootstrap only (used when the store is empty). Once any events are
    /// known, team coverage is derived from them and this list is ignored — so a team
    /// here that never qualified costs nothing beyond the first sweep.
    /// Names must match TheSportsDB's `strTeam` exactly; unmatched names are skipped.
    static let seed: [String] = [
        "Netherlands", "Japan", "Germany", "Spain", "France", "England", "Brazil",
        "Argentina", "Portugal", "Belgium", "Croatia", "Italy", "Uruguay", "Mexico",
        "USA", "Canada", "Morocco", "Senegal", "Switzerland", "Denmark", "Sweden",
        "Norway", "Poland", "Austria", "Colombia", "Ecuador", "Australia",
        "South Korea", "Saudi Arabia", "Iran", "Qatar", "Egypt", "Tunisia",
        "Algeria", "Ghana", "Ivory Coast", "Cape Verde", "Nigeria", "Cameroon",
        "Paraguay", "Peru", "Chile", "New Zealand", "Iraq", "Jordan", "Uzbekistan",
        "Turkey", "Czech Republic", "Scotland", "South Africa", "Haiti", "Curaçao",
    ]

    /// Resolve a team's id (cached) then union its last + next matches.
    /// Returns the full snapshot so the UI can update progressively.
    func syncTeam(_ name: String) async -> [Match] {
        let id: String
        if let cached = teamID[name] {
            id = cached
        } else if let resolved = await resolveTeamID(name) {
            teamID[name] = resolved
            id = resolved
        } else {
            return snapshot()
        }
        var changed = false
        for kind in ["eventslast", "eventsnext"] {
            if let matches = await fetchTeamEvents(id: id, endpoint: kind) {
                for m in matches { events[m.id] = m; changed = true }
            }
        }
        if changed { saveCache() }
        return snapshot()
    }

    private func snapshot() -> [Match] {
        events.values.sorted {
            ($0.kickoff ?? .distantFuture) < ($1.kickoff ?? .distantFuture)
        }
    }

    /// Fetch goals/cards/subs for the given match ids and merge into the timeline
    /// store. Each id is one request, so the Store passes only the ids that need it
    /// (live matches always; finished matches only until a timeline is cached).
    /// Returns the full timeline map for the UI.
    func syncTimelines(_ ids: [String]) async -> [String: MatchTimeline] {
        var changed = false
        for id in ids {
            if let tl = await fetchTimeline(id: id) {
                timelines[id] = tl
                changed = true
            }
        }
        if changed { saveCache() }
        return timelines
    }

    private func fetchTimeline(id: String) async -> MatchTimeline? {
        await get("\(base)/lookuptimeline.php?id=\(id)") { data in
            let r = try JSONDecoder().decode(TimelineResponse.self, from: data)
            let events = (r.timeline ?? []).compactMap { $0.toEvent() }
            return MatchTimeline(events: events)
        }
    }

    /// Fetch the whole openfootball file (one request, separate host) and store both
    /// the full fixture list (drives standings + bracket) and the per-team scorer
    /// index (overlays TheSportsDB's incomplete goal list). Returns the scorer map;
    /// fixtures are read separately via `allOFFixtures()`.
    func syncOpenFootball() async -> [String: OFScorers] {
        guard let url = URL(string: openFootballURL) else { return ofScorers }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return ofScorers }
            let root = try JSONDecoder().decode(OFRoot.self, from: data)
            let fixtures = (root.matches ?? []).compactMap { $0.toFixture() }
            guard !fixtures.isEmpty else { return ofScorers }
            ofFixtures = fixtures
            ofScorers = Self.buildScorers(from: fixtures)
            saveCache()
        } catch {
            // Network/decoding failure → keep whatever's cached.
        }
        return ofScorers
    }

    /// Per-team scorer index keyed by teamPairKey, from fixtures that have goals.
    private static func buildScorers(from fixtures: [OFFixture]) -> [String: OFScorers] {
        var built: [String: OFScorers] = [:]
        for f in fixtures where !f.goals1.isEmpty || !f.goals2.isEmpty {
            var s = OFScorers()
            s.byTeam[normalizeTeam(f.team1)] = f.goals1
            s.byTeam[normalizeTeam(f.team2)] = f.goals2
            built[teamPairKey(f.team1, f.team2)] = s
        }
        return built
    }

    // MARK: Raw requests (all throttled)

    private func fetchDay(_ date: String) async -> [Match]? {
        await get("\(base)/eventsday.php?d=\(date)&l=\(leagueID)") { data in
            (try JSONDecoder().decode(APIResponse.self, from: data).events ?? [])
                .compactMap { $0.toMatch() }
        }
    }

    private func fetchTeamEvents(id: String, endpoint: String) async -> [Match]? {
        await get("\(base)/\(endpoint).php?id=\(id)") { data in
            let r = try JSONDecoder().decode(TeamEventsResponse.self, from: data)
            return (r.results ?? r.events ?? [])
                .filter { $0.idLeague == self.leagueID }   // World Cup only
                .compactMap { $0.toMatch() }
        }
    }

    private func resolveTeamID(_ name: String) async -> String? {
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return await get("\(base)/searchteams.php?t=\(encoded)") { data in
            let r = try JSONDecoder().decode(TeamSearchResponse.self, from: data)
            return (r.teams ?? [])
                .first { $0.strSport == "Soccer" && $0.strTeam == name }?.idTeam
        }
    }

    /// Throttled GET with 429 backoff. Returns nil on any failure.
    private func get<T>(_ urlString: String, attempt: Int = 0, decode: @Sendable (Data) throws -> T?) async -> T? {
        await throttle()
        guard let url = URL(string: urlString) else { return nil }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 429 {
                if attempt < 3 {
                    try? await Task.sleep(nanoseconds: UInt64(1_000_000_000) << attempt)
                    return await get(urlString, attempt: attempt + 1, decode: decode)
                }
                return nil
            }
            return try decode(data)
        } catch {
            return nil
        }
    }

    private func throttle() async {
        if let last = lastRequestAt {
            let elapsed = Date().timeIntervalSince(last)
            if elapsed < minSpacing {
                try? await Task.sleep(nanoseconds: UInt64((minSpacing - elapsed) * 1_000_000_000))
            }
        }
        lastRequestAt = Date()
    }
}

// MARK: - Extra response shapes

struct TeamEventsResponse: Decodable {
    let results: [APIEvent]?
    let events: [APIEvent]?
}

struct TeamSearchResponse: Decodable {
    let teams: [TeamInfo]?
}

struct TeamInfo: Decodable {
    let idTeam: String?
    let strTeam: String?
    let strSport: String?
}
