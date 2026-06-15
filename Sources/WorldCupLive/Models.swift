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

    // Kickoff is an absolute instant (parsed from the UTC timestamp); these
    // formatters render it in the *device's local* time zone explicitly.
    static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.timeZone = .current
        return f
    }()

    static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = "EEE dd/MM"
        f.timeZone = .current
        return f
    }()

    static let dayKeyFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f
    }()
}

// MARK: - Timeline (goals, cards, subs)

/// One in-match incident from TheSportsDB's `lookuptimeline` endpoint.
/// Codable so a finished match's timeline is cached to disk and never refetched.
struct TimelineEvent: Identifiable, Equatable, Codable {
    let id: String          // idTimeline
    let kind: Kind
    let detail: String?     // "Yellow Card" / "Red Card" / "Normal Goal" / "Penalty"…
    let minute: Int?
    let player: String?
    let assist: String?
    let isHome: Bool

    enum Kind: String, Codable {
        case goal, card, subst, other

        init(raw: String?) {
            switch (raw ?? "").lowercased() {
            case "goal":  self = .goal
            case "card":  self = .card
            case "subst": self = .subst
            default:      self = .other
            }
        }
    }

    var isRedCard: Bool { kind == .card && (detail ?? "").lowercased().contains("red") }
    var isYellowCard: Bool { kind == .card && (detail ?? "").lowercased().contains("yellow") }
    var minuteText: String { minute.map { "\($0)'" } ?? "" }
}

/// Aggregated, display-ready summary of a match's timeline.
struct MatchTimeline: Equatable, Codable {
    var events: [TimelineEvent] = []

    var goals: [TimelineEvent] { events.filter { $0.kind == .goal } }
    var homeScorers: [TimelineEvent] { goals.filter { $0.isHome } }
    var awayScorers: [TimelineEvent] { goals.filter { !$0.isHome } }

    /// Goals the timeline is missing for a side, vs the official score. The free API
    /// often omits some goal events, so we surface "còn N chưa có tên" rather than
    /// imply the listed scorers are complete. `nil`/0 when the list matches the score.
    func missingGoals(homeScore: Int?, awayScore: Int?, isHome: Bool) -> Int {
        let score = (isHome ? homeScore : awayScore) ?? 0
        let listed = isHome ? homeScorers.count : awayScorers.count
        return max(0, score - listed)
    }

    var homeYellow: Int { events.filter { $0.isHome && $0.isYellowCard }.count }
    var awayYellow: Int { events.filter { !$0.isHome && $0.isYellowCard }.count }
    var homeRed: Int { events.filter { $0.isHome && $0.isRedCard }.count }
    var awayRed: Int { events.filter { !$0.isHome && $0.isRedCard }.count }

    var totalYellow: Int { homeYellow + awayYellow }
    var totalRed: Int { homeRed + awayRed }
    var isEmpty: Bool { events.isEmpty }
}

// MARK: - openfootball (supplemental goal scorers)

/// TheSportsDB's free timeline often omits goals, so we overlay the full scorer
/// list from openfootball/worldcup.json (static, key-free). These decode that file.
struct OFRoot: Decodable {
    let matches: [OFMatch]?
}

struct OFMatch: Decodable {
    let date: String?
    let round: String?
    let num: Int?
    let group: String?
    let team1: String?
    let team2: String?
    let score: OFScore?
    let goals1: [OFGoal]?
    let goals2: [OFGoal]?

    /// Flatten into the cached fixture (full-time score split out).
    func toFixture() -> OFFixture? {
        guard let t1 = team1, let t2 = team2 else { return nil }
        let ft = score?.ft
        return OFFixture(
            num: num, round: round, group: group,
            team1: t1, team2: t2,
            ft1: ft?.count == 2 ? ft?[0] : nil,
            ft2: ft?.count == 2 ? ft?[1] : nil,
            goals1: (goals1 ?? []).map { $0.toEvent(team: t1) },
            goals2: (goals2 ?? []).map { $0.toEvent(team: t2) }
        )
    }
}

struct OFScore: Decodable {
    let ft: [Int]?
    let ht: [Int]?
}

/// A flattened openfootball fixture, persisted to disk. Drives standings + bracket.
struct OFFixture: Equatable, Codable {
    let num: Int?           // match number (knockout uses 73–104)
    let round: String?      // "Group A" matchday text or "Final" / "Quarter-final" / …
    let group: String?      // "Group A".."Group L" (nil for knockout)
    let team1: String       // real name OR a ref like "1A", "W74", "L101"
    let team2: String
    let ft1: Int?           // full-time goals; nil = not played
    let ft2: Int?
    var goals1: [TimelineEvent] = []
    var goals2: [TimelineEvent] = []

    var played: Bool { ft1 != nil && ft2 != nil }
    var winner: String? {
        guard let a = ft1, let b = ft2 else { return nil }
        return a > b ? team1 : (b > a ? team2 : nil)   // nil on draw (knockout: ignore, PK rare in data)
    }
    var loser: String? {
        guard let a = ft1, let b = ft2 else { return nil }
        return a > b ? team2 : (b > a ? team1 : nil)
    }
}

// MARK: - Standings (group stage)

struct StandingRow: Identifiable, Equatable {
    let team: String
    var played = 0, win = 0, draw = 0, loss = 0, gf = 0, ga = 0
    var id: String { team }
    var gd: Int { gf - ga }
    var points: Int { win * 3 + draw }
}

enum Standings {
    /// Compute a group's table from played fixtures. Sort: pts → gd → gf → name.
    static func table(group: String, fixtures: [OFFixture]) -> [StandingRow] {
        var rows: [String: StandingRow] = [:]
        func row(_ t: String) -> StandingRow { rows[t] ?? StandingRow(team: t) }
        for f in fixtures where f.group == group && f.played {
            guard let a = f.ft1, let b = f.ft2 else { continue }
            var r1 = row(f.team1), r2 = row(f.team2)
            r1.played += 1; r2.played += 1
            r1.gf += a; r1.ga += b; r2.gf += b; r2.ga += a
            if a > b { r1.win += 1; r2.loss += 1 }
            else if b > a { r2.win += 1; r1.loss += 1 }
            else { r1.draw += 1; r2.draw += 1 }
            rows[f.team1] = r1; rows[f.team2] = r2
        }
        // Include teams that haven't played yet (from unplayed group fixtures).
        for f in fixtures where f.group == group {
            if rows[f.team1] == nil { rows[f.team1] = StandingRow(team: f.team1) }
            if rows[f.team2] == nil { rows[f.team2] = StandingRow(team: f.team2) }
        }
        return rows.values.sorted {
            if $0.points != $1.points { return $0.points > $1.points }
            if $0.gd != $1.gd { return $0.gd > $1.gd }
            if $0.gf != $1.gf { return $0.gf > $1.gf }
            return $0.team < $1.team
        }
    }

    /// All group letters present, sorted ("Group A"..). Returns the bare letters.
    static func groups(_ fixtures: [OFFixture]) -> [String] {
        Set(fixtures.compactMap { $0.group }).sorted()
    }
}

// MARK: - Knockout bracket

enum Bracket {
    /// Knockout fixtures keyed by match number for O(1) ref resolution.
    static func byNum(_ fixtures: [OFFixture]) -> [Int: OFFixture] {
        var m: [Int: OFFixture] = [:]
        for f in fixtures where f.num != nil && f.group == nil { m[f.num!] = f }
        return m
    }

    /// Resolve a team ref into a display name.
    ///  • "W74"  → winner of match 74 (real name once played)
    ///  • "L101" → loser of match 101
    ///  • "1A"   → group placement; resolved to the real team once the group is decided
    ///  • real name → returned as-is
    /// Returns a human label even when unresolved ("Thắng T74", "Nhất bảng A").
    static func resolve(_ ref: String, byNum: [Int: OFFixture], fixtures: [OFFixture]) -> String {
        if ref.hasPrefix("W"), let n = Int(ref.dropFirst()) {
            return byNum[n]?.winner ?? "Thắng T\(n)"
        }
        if ref.hasPrefix("L"), let n = Int(ref.dropFirst()) {
            return byNum[n]?.loser ?? "Thua T\(n)"
        }
        // Group placement like "1A" / "2B" (skip the 3rd-place combos like "3A/B/C").
        if ref.count == 2, let rank = Int(ref.prefix(1)), "ABCDEFGHIJKL".contains(ref.suffix(1)) {
            let group = "Group \(ref.suffix(1))"
            let table = Standings.table(group: group, fixtures: fixtures)
            // Only trust placement once every group match is played.
            let groupDone = fixtures.filter { $0.group == group }.allSatisfy { $0.played }
            if groupDone, table.count >= rank { return table[rank - 1].team }
            return "\(rank == 1 ? "Nhất" : "Nhì") bảng \(ref.suffix(1))"
        }
        return ref   // already a real name, or a 3rd-place combo we show verbatim
    }
}

struct OFGoal: Decodable {
    let name: String?
    let minute: OFMinute?       // can be Int or "90+4"
    let owngoal: Bool?
    let penalty: Bool?

    /// Build a goal TimelineEvent. `isHome` is left false here — openfootball goals
    /// are stored per team name and assigned to home/away at display time.
    func toEvent(team: String) -> TimelineEvent {
        var detail: String? = nil
        if owngoal == true { detail = "Phản lưới" }
        else if penalty == true { detail = "Penalty" }
        let min = minute?.intValue
        // Stable id so SwiftUI ForEach diffing is well-behaved.
        let id = "of-\(normalizeTeam(team))-\(min ?? 0)-\(name ?? "")"
        return TimelineEvent(id: id, kind: .goal, detail: detail,
                             minute: min, player: name, assist: nil, isHome: false)
    }
}

/// openfootball scorers for one match, indexed by *normalized team name* (not
/// home/away — openfootball's team1/team2 order needn't match TheSportsDB's).
/// At display time we look up by `normalizeTeam(match.home/away)`.
struct OFScorers: Equatable, Codable {
    var byTeam: [String: [TimelineEvent]] = [:]
}

/// openfootball encodes minute as a number *or* a string like "90+4".
enum OFMinute: Decodable {
    case value(Int)
    case raw(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { self = .value(i) }
        else { self = .raw((try? c.decode(String.self)) ?? "") }
    }

    /// Leading minute as Int ("90+4" → 90, 67 → 67).
    var intValue: Int? {
        switch self {
        case .value(let i): return i
        case .raw(let s):   return Int(s.prefix { $0.isNumber })
        }
    }
}

/// Stable, order-independent key for pairing an openfootball match with a
/// TheSportsDB one: the two team names, normalized and sorted. (Date is skipped —
/// openfootball's date is the US-local match date and can differ from the device's
/// local date by a day; a given team pair plays at most once in a WC anyway.)
func teamPairKey(_ a: String, _ b: String) -> String {
    [normalizeTeam(a), normalizeTeam(b)].sorted().joined(separator: "|")
}

/// Lowercase, strip diacritics, unify separators — so "Bosnia & Herzegovina" and
/// "Bosnia-Herzegovina" collapse to the same token.
func normalizeTeam(_ name: String) -> String {
    let folded = name.folding(options: .diacriticInsensitive, locale: nil).lowercased()
    let cleaned = folded.map { ch -> Character in
        (ch == "&" || ch == "-" || ch == ".") ? " " : ch
    }
    return String(cleaned).split(separator: " ").joined(separator: " ")
}

// MARK: - Raw API decoding

struct APIResponse: Decodable {
    let events: [APIEvent]?
}

/// Raw `lookuptimeline` payload.
struct TimelineResponse: Decodable {
    let timeline: [APITimeline]?
}

struct APITimeline: Decodable {
    let idTimeline: String?
    let strTimeline: String?
    let strTimelineDetail: String?
    let intTime: String?
    let strPlayer: String?
    let strAssist: String?
    let strHome: String?

    func toEvent() -> TimelineEvent? {
        guard let id = idTimeline else { return nil }
        return TimelineEvent(
            id: id,
            kind: TimelineEvent.Kind(raw: strTimeline),
            detail: strTimelineDetail,
            minute: intTime.flatMap { Int($0) },
            player: strPlayer,
            assist: strAssist,
            isHome: (strHome ?? "").lowercased() == "yes"
        )
    }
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
