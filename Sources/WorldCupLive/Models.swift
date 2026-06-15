import Foundation

/// One World Cup match, decoded from TheSportsDB `eventsday` payload.
/// Codable so the whole store can be persisted to disk between launches.
struct Match: Identifiable, Equatable, Codable {
    let id: String
    let home: String
    let away: String
    let homeBadge: String?
    let awayBadge: String?
    let homeScore: Int?
    let awayScore: Int?
    let kickoff: Date?      // UTC kickoff
    let rawStatus: String   // NS / FT / 1H / 2H / HT / etc.
    let venue: String?
    let round: String?
    let group: String?      // group letter, e.g. "C" (group stage only)
    let city: String?       // host city, e.g. "Foxborough, MA"
    let spectators: Int?    // attendance, when reported

    enum State {
        case upcoming, live, finished, other
    }

    var state: State {
        let s = rawStatus.uppercased()
        if ["FT", "AET", "PEN", "AOT", "MATCH FINISHED"].contains(s) { return .finished }
        if ["NS", "", "TBD", "NOT STARTED"].contains(s) { return .upcoming }
        if ["PST", "POSTP", "POSTPONED", "CANC", "CANCELLED", "ABD", "SUSP"].contains(s) { return .other }
        // 1H, 2H, HT, ET, BT, P, LIVE, or a minute number => in progress
        return .live
    }

    /// Short human label for the status chip.
    var statusLabel: String {
        switch state {
        case .finished: return "FT"
        case .upcoming: return "Sắp đá"
        case .live:
            let s = rawStatus.uppercased()
            if s == "HT" { return "HT" }
            return rawStatus.isEmpty ? "LIVE" : rawStatus
        case .other: return rawStatus.isEmpty ? "—" : rawStatus
        }
    }

    var scoreText: String {
        guard let h = homeScore, let a = awayScore else { return "vs" }
        return "\(h) – \(a)"
    }

    // MARK: Top-team highlighting

    /// Elite national teams (≈ FIFA top ranking). Names must match TheSportsDB's
    /// `strTeam`. Used to flag marquee fixtures so the operator spots them at a glance.
    static let topTeams: Set<String> = [
        "Argentina", "France", "Spain", "England", "Brazil", "Portugal",
        "Netherlands", "Belgium", "Italy", "Germany", "Croatia", "Uruguay",
    ]

    var homeIsTop: Bool { Self.topTeams.contains(home) }
    var awayIsTop: Bool { Self.topTeams.contains(away) }

    /// How many elite teams are in this match: 0, 1, or 2.
    var topCount: Int { (homeIsTop ? 1 : 0) + (awayIsTop ? 1 : 0) }

    /// Marquee fixture — both sides are top teams.
    var isBlockbuster: Bool { topCount == 2 }
    /// At least one top team on the pitch.
    var hasTopTeam: Bool { topCount >= 1 }

    /// "HH:mm" local kickoff time, or "—" when unknown.
    var timeText: String {
        guard let k = kickoff else { return "—" }
        return Self.timeFmt.string(from: k)
    }

    /// Short local date: "Hôm nay" / "Mai" / "Th 4 17/06".
    var dayLabel: String {
        guard let k = kickoff else { return "Chưa rõ ngày" }
        let cal = Calendar.current
        if cal.isDateInToday(k) { return "Hôm nay" }
        if cal.isDateInTomorrow(k) { return "Ngày mai" }
        return Self.dayFmt.string(from: k)
    }

    /// Stable key for grouping/sorting upcoming matches by calendar day.
    var dayKey: String {
        guard let k = kickoff else { return "9999" }
        return Self.dayKeyFmt.string(from: k)
    }

    /// Stage label: "Bảng C" during the group stage. (TheSportsDB's `intRound` is
    /// ambiguous for knockouts — group matches also carry round 1/2/3 — so we only
    /// label the group, which `strGroup` reports reliably.)
    var stageLabel: String? {
        guard let g = group, !g.isEmpty else { return nil }
        return "Bảng \(g)"
    }

    /// "Sân vận động · Thành phố", skipping whichever part is missing.
    var venueLine: String? {
        let parts = [venue, city].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Attendance like "64.146 khán giả", when reported.
    var crowdLine: String? {
        guard let s = spectators, s > 0 else { return nil }
        return "\(Self.groupedNum.string(from: NSNumber(value: s)) ?? "\(s)") khán giả"
    }

    static let groupedNum: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .decimal
        f.groupingSeparator = "."
        return f
    }()

    static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = "EEE dd/MM"
        return f
    }()

    static let dayKeyFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

// MARK: - Raw API decoding

struct APIResponse: Decodable {
    let events: [APIEvent]?
}

struct APIEvent: Decodable {
    let idEvent: String?
    let idLeague: String?
    let strHomeTeam: String?
    let strAwayTeam: String?
    let strHomeTeamBadge: String?
    let strAwayTeamBadge: String?
    let intHomeScore: String?
    let intAwayScore: String?
    let strTimestamp: String?
    let dateEvent: String?
    let strTime: String?
    let strStatus: String?
    let strVenue: String?
    let intRound: String?
    let strGroup: String?
    let strCity: String?
    let intSpectators: String?

    func toMatch() -> Match? {
        guard let id = idEvent,
              let home = strHomeTeam,
              let away = strAwayTeam else { return nil }
        return Match(
            id: id,
            home: home,
            away: away,
            homeBadge: strHomeTeamBadge,
            awayBadge: strAwayTeamBadge,
            homeScore: intHomeScore.flatMap { Int($0) },
            awayScore: intAwayScore.flatMap { Int($0) },
            kickoff: Self.parseDate(timestamp: strTimestamp, date: dateEvent, time: strTime),
            rawStatus: strStatus ?? "",
            venue: strVenue,
            round: intRound,
            group: strGroup,
            city: strCity,
            spectators: intSpectators.flatMap { Int($0) }
        )
    }

    private static let isoFmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoNoTZ: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    static func parseDate(timestamp: String?, date: String?, time: String?) -> Date? {
        if let ts = timestamp, !ts.isEmpty {
            if let d = isoFmt.date(from: ts) { return d }
            if let d = isoNoTZ.date(from: ts) { return d }
        }
        if let date = date {
            let t = (time ?? "00:00:00").replacingOccurrences(of: "+00:00", with: "")
            let combined = "\(date)T\(t.prefix(8))"
            return isoNoTZ.date(from: combined)
        }
        return nil
    }
}
