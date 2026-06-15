import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class Store: ObservableObject {
    @Published var matches: [Match] = []
    @Published var lastUpdated: Date?
    @Published var loading = false
    @Published var errorText: String?

    /// Background enrichment progress, so the UI can show "đang tải N/M đội"
    /// instead of looking frozen during the multi-minute first sweep.
    @Published var syncing = false
    @Published var syncDone = 0
    @Published var syncTotal = 0

    private var snapshot: [String: Match] = [:]
    private var tickTimer: Timer?
    private var lastFullSync: Date?
    private var firstLoad = true

    // Adaptive polling — once the full team data is built (and cached to disk), we
    // stop sweeping on a fixed clock and instead schedule around the next kickoff:
    //  • a match is live            → poll fast to follow the score,
    //  • a kickoff is imminent      → poll to catch the exact start,
    //  • the next match is far off  → sleep until just before it (no requests),
    //  • periodically               → one full sweep to pick up later-round fixtures.
    // All of this stays well under the free key's 30 req/min ceiling.
    private let livePoll: TimeInterval    = 30          // a match is in progress
    private let prematchPoll: TimeInterval = 60         // within prefetchLead of kickoff
    private let prefetchLead: TimeInterval = 12 * 60    // start watching 12 min before KO
    private let fullInterval: TimeInterval = 2 * 3600   // re-sweep schedule at least this often
    private let maxSleep: TimeInterval     = 2 * 3600   // cap idle sleep so new fixtures surface

    var live: [Match]     { matches.filter { $0.state == .live } }
    var upcoming: [Match] { matches.filter { $0.state == .upcoming || $0.state == .other } }
    var finished: [Match] { matches.filter { $0.state == .finished }.reversed() }

    func start() {
        requestNotifPermission()
        Task { await initialLoad(); scheduleNextTick() }
    }

    /// Manual refresh button.
    func refresh() async { await fullSync(); scheduleNextTick() }

    // MARK: Adaptive scheduler

    /// One scheduler step: do the cheapest fetch the current state needs, then
    /// schedule the next wake-up for when something is actually expected to change.
    private func tick() async {
        let now = Date()
        let needFull = lastFullSync.map { now.timeIntervalSince($0) >= fullInterval } ?? true

        if needFull {
            await fullSync()                    // sweep window + enrich (catches new fixtures/results)
        } else if !live.isEmpty || nextKickoff().map({ $0.timeIntervalSinceNow <= prefetchLead }) == true {
            await liveRefresh()                 // a match is live or about to start → check today only
        }
        // else: nothing imminent → no request this tick.

        scheduleNextTick()
    }

    /// Pick the delay until the next tick from the current schedule state.
    private func scheduleNextTick() {
        let delay: TimeInterval
        if !live.isEmpty {
            delay = livePoll
        } else if let next = nextKickoff() {
            let until = next.timeIntervalSinceNow
            if until <= prefetchLead {
                delay = prematchPoll                       // imminent → poll to catch kickoff
            } else {
                delay = min(until - prefetchLead, maxSleep) // sleep until just before KO (capped)
            }
        } else {
            delay = fullInterval                            // nothing upcoming → occasional sweep
        }

        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: max(delay, 1), repeats: false) { [weak self] _ in
            Task { await self?.tick() }
        }
    }

    /// Earliest future kickoff among upcoming matches, if any.
    private func nextKickoff() -> Date? {
        let now = Date()
        return upcoming
            .compactMap { $0.kickoff }
            .filter { $0 > now }
            .min()
    }

    /// First run: render the disk cache instantly (no network, no rate-limit wait),
    /// then sweep the date window and enrich per-team to pick up live/new fixtures.
    private func initialLoad() async {
        loading = true
        let cached = await WorldCupAPI.shared.loadCache()
        if !cached.isEmpty { matches = cached; errorText = nil }   // show last session immediately
        await fullSync()           // refresh window + enrich any teams still worth polling
        firstLoad = false          // only now: avoids a notification burst during initial enrichment
    }

    /// Frequent, cheap: only today via eventsday for live score changes.
    private func liveRefresh() async {
        let today = await WorldCupAPI.shared.dateStrings(daysBack: 0, daysForward: 1)
        apply(await WorldCupAPI.shared.syncDays(today))
    }

    /// Occasional: re-sweep window + re-enrich teams to catch new fixtures/results.
    /// Teams whose matches are all long-finished are skipped by `knownTeams()`, so as
    /// the tournament narrows this sweep shrinks toward just the teams still playing.
    private func fullSync() async {
        let days = await WorldCupAPI.shared.dateStrings(daysBack: 6, daysForward: 16)
        apply(await WorldCupAPI.shared.syncDays(days))
        await enrichByTeam()
        lastFullSync = Date()
    }

    /// Walk every known team and union their last/next matches into the store.
    /// Applies the snapshot after each team so the UI fills in progressively.
    private func enrichByTeam() async {
        let teams = await WorldCupAPI.shared.knownTeams()
        syncing = true
        syncTotal = teams.count
        syncDone = 0
        for t in teams {
            apply(await WorldCupAPI.shared.syncTeam(t))
            syncDone += 1
        }
        syncing = false
    }

    private func apply(_ fresh: [Match]) {
        loading = false
        guard !fresh.isEmpty else {
            if matches.isEmpty { errorText = "Đang tải dữ liệu… (API miễn phí có giới hạn tốc độ)" }
            return
        }
        errorText = nil
        diffAndNotify(fresh)
        matches = fresh
        lastUpdated = Date()
    }

    // MARK: Notifications

    private func diffAndNotify(_ fresh: [Match]) {
        // Skip notifications on the very first load to avoid a burst.
        let silent = firstLoad
        for m in fresh {
            let prev = snapshot[m.id]
            if !silent {
                // Kickoff: transitioned into live state.
                if prev?.state != .live && m.state == .live {
                    notify(title: "🟢 Trận đấu bắt đầu!",
                           body: "\(m.home) vs \(m.away) đã bắt đầu.")
                }
                // Score change while live (or newly finished with a goal).
                let prevScore = (prev?.homeScore ?? 0, prev?.awayScore ?? 0)
                let newScore = (m.homeScore ?? 0, m.awayScore ?? 0)
                if let _ = m.homeScore, prev?.homeScore != nil || m.state != .upcoming {
                    if newScore != prevScore && (m.state == .live || (prev?.state == .live && m.state == .finished)) {
                        notify(title: "⚽️ \(m.home) \(newScore.0)–\(newScore.1) \(m.away)",
                               body: "Tỉ số cập nhật! (\(m.statusLabel))")
                    }
                }
                // Full time.
                if prev?.state == .live && m.state == .finished {
                    notify(title: "🏁 Kết thúc: \(m.home) \(m.scoreText) \(m.away)",
                           body: "Trận đấu đã kết thúc.")
                }
            }
            snapshot[m.id] = m
        }
    }

    private func requestNotifPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
