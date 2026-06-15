import SwiftUI

/// Filter for the "upcoming" column, so the operator can cut to the good games.
enum UpcomingFilter: String, CaseIterable, Identifiable {
    case all = "Tất cả"
    case good = "Trận hay"        // at least one top team
    case blockbuster = "Đại chiến" // both teams top

    var id: String { rawValue }

    func keep(_ m: Match) -> Bool {
        switch self {
        case .all:         return true
        case .good:        return m.hasTopTeam
        case .blockbuster: return m.isBlockbuster
        }
    }
}

enum MainTab: String, CaseIterable, Identifiable {
    case matches = "Trận đấu"
    case standings = "Bảng xếp hạng"
    case bracket = "Sơ đồ"
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var upcomingFilter: UpcomingFilter = .all
    @State private var selectedTab: MainTab = .matches
    @State private var didAutoSelect = false

    var body: some View {
        ZStack {
            // World Cup themed gradient backdrop.
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.10, blue: 0.30),
                         Color(red: 0.30, green: 0.05, blue: 0.22)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                if store.syncing && store.syncTotal > 0 {
                    ProgressView(value: Double(store.syncDone), total: Double(store.syncTotal))
                        .progressViewStyle(.linear)
                        .tint(.cyan)
                        .frame(height: 2)
                }
                Divider().background(Color.white.opacity(0.15))
                content
            }
        }
        .frame(minWidth: 1200, minHeight: 760)
        .preferredColorScheme(.dark)
        // Pick the tab that fits the tournament phase once, when data first loads;
        // after that, respect whatever the operator selects manually.
        .onChange(of: store.ofFixtures.count) { _ in autoSelectTab() }
        .onAppear { autoSelectTab() }
    }

    private func autoSelectTab() {
        guard !didAutoSelect, !store.ofFixtures.isEmpty else { return }
        didAutoSelect = true
        selectedTab = store.tournamentPhase == .knockout ? .bracket : .standings
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Text("⚽️").font(.system(size: 30))
            VStack(alignment: .leading, spacing: 2) {
                Text("FIFA World Cup 2026")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                HStack(spacing: 6) {
                    if store.loading || store.syncing {
                        ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                    }
                    Text(statusLine)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            Spacer()
            // Tab switcher — auto-set by phase, manually overridable.
            Picker("Màn", selection: $selectedTab) {
                ForEach(MainTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            // At-a-glance counts so the operator sees the whole picture instantly.
            countPill(value: store.live.count, label: "ĐANG ĐÁ", accent: .red, pulse: !store.live.isEmpty)
            countPill(value: store.upcoming.count, label: "SẮP TỚI", accent: .cyan)
            countPill(value: store.finished.count, label: "ĐÃ XONG", accent: .green)
            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .padding(8)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Làm mới")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func countPill(value: Int, label: String, accent: Color, pulse: Bool = false) -> some View {
        HStack(spacing: 7) {
            if pulse { Circle().fill(accent).frame(width: 8, height: 8) }
            Text("\(value)")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(accent.opacity(0.16)))
        .overlay(Capsule().stroke(accent.opacity(0.4), lineWidth: 1))
    }

    private var statusLine: String {
        if let e = store.errorText { return e }
        if store.syncing {
            let pct = store.syncTotal > 0 ? " (\(store.syncDone)/\(store.syncTotal) đội)" : ""
            let base = store.matches.isEmpty ? "Đang tải lịch thi đấu…" : "Đang cập nhật nền…"
            return "\(base)\(pct)"
        }
        if let t = store.lastUpdated {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            return "Cập nhật \(f.string(from: t)) · tự động mỗi 30s"
        }
        return "Đang tải lịch thi đấu…"
    }

    // MARK: Content — tabbed: matches (2 columns) / standings / bracket

    @ViewBuilder
    private var content: some View {
        if store.matches.isEmpty && store.loading && store.ofFixtures.isEmpty {
            ProgressView("Đang tải…")
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch selectedTab {
            case .matches:   matchesContent
            case .standings: StandingsView(fixtures: store.ofFixtures, badges: store.teamBadges)
            case .bracket:   BracketView(fixtures: store.ofFixtures)
            }
        }
    }

    private var matchesContent: some View {
        HStack(alignment: .top, spacing: 0) {
            // LEFT — what's happening / already happened.
            leftColumn
                .frame(maxWidth: .infinity)
            Divider().background(Color.white.opacity(0.12))
            // RIGHT — what's coming up, grouped by date.
            rightColumn
                .frame(maxWidth: .infinity)
        }
    }

    private var leftColumn: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                section(title: "🔴 ĐANG ĐÁ", matches: store.live, accent: .red, highlight: true,
                        empty: "Hiện chưa có trận nào đang diễn ra.")
                section(title: "✅ ĐÃ KẾT THÚC", matches: store.finished, accent: .green,
                        empty: "Chưa có kết quả.")
            }
            .padding(20)
        }
    }

    private var rightColumn: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 6) {
                    Text("📅 SẮP DIỄN RA")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.cyan)
                    Text("(\(filteredUpcoming.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.4))
                }
                .padding(.leading, 4)

                Picker("Lọc", selection: $upcomingFilter) {
                    ForEach(UpcomingFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if store.upcoming.isEmpty {
                    emptyHint("Chưa có lịch sắp tới.")
                } else if filteredUpcoming.isEmpty {
                    emptyHint("Không có trận nào khớp bộ lọc.")
                } else {
                    ForEach(upcomingByDay, id: \.0) { day, matches in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(matches.first?.dayLabel ?? day)
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.cyan.opacity(0.18)))
                            ForEach(matches) { m in
                                matchRow(m, accent: .cyan)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    /// Upcoming matches after applying the active filter.
    private var filteredUpcoming: [Match] {
        store.upcoming.filter { upcomingFilter.keep($0) }
    }

    /// Filtered upcoming matches grouped by calendar day, days in chronological order.
    private var upcomingByDay: [(String, [Match])] {
        let groups = Dictionary(grouping: filteredUpcoming, by: { $0.dayKey })
        return groups.keys.sorted().map { key in
            (key, groups[key]!.sorted { ($0.kickoff ?? .distantFuture) < ($1.kickoff ?? .distantFuture) })
        }
    }

    @ViewBuilder
    private func section(title: String, matches: [Match], accent: Color,
                         highlight: Bool = false, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(accent)
                Text("(\(matches.count))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.4))
            }
            .padding(.leading, 4)
            if matches.isEmpty {
                emptyHint(empty)
            } else {
                ForEach(matches) { m in
                    matchRow(m, accent: accent, highlight: highlight)
                }
            }
        }
    }

    /// Build a MatchRow with merged scorers (openfootball-preferred) + cards timeline.
    private func matchRow(_ m: Match, accent: Color, highlight: Bool = false) -> some View {
        let s = store.scorers(for: m)
        return MatchRow(match: m, accent: accent, highlight: highlight,
                        timeline: store.timelines[m.id],
                        homeScorers: s.home, awayScorers: s.away)
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(.white.opacity(0.35))
            .padding(.vertical, 14)
            .padding(.horizontal, 4)
    }
}

struct MatchRow: View {
    let match: Match
    let accent: Color
    var highlight: Bool = false
    var timeline: MatchTimeline? = nil       // TheSportsDB: source of cards
    var homeScorers: [TimelineEvent] = []    // merged (openfootball-preferred) scorers
    var awayScorers: [TimelineEvent] = []

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                // Date + time column, so the operator sees *when* without extra taps.
                VStack(spacing: 2) {
                    Text(match.dayLabel)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.5))
                        .lineLimit(1)
                    Text(match.timeText)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundColor(.white.opacity(0.85))
                        .monospacedDigit()
                }
                .frame(width: 62)

                // Home
                teamSide(name: match.home, badge: match.homeBadge, alignment: .trailing)

                // Center: score / vs + status
                VStack(spacing: 4) {
                    Text(match.scoreText)
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                    statusChip
                }
                .frame(minWidth: 72)

                // Away
                teamSide(name: match.away, badge: match.awayBadge, alignment: .leading)
            }
            scorersLine
            cardsLine
            metaLine
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(rowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(strokeColor, lineWidth: strokeWidth)
        )
        // Marquee fixtures (two top teams) get a soft golden glow to pop out.
        .shadow(color: match.isBlockbuster ? Self.gold.opacity(0.5) : .clear,
                radius: match.isBlockbuster ? 10 : 0)
        .overlay(alignment: .topTrailing) {
            if match.isBlockbuster {
                Text("⭐️ ĐẠI CHIẾN")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(.black)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Self.gold))
                    .offset(x: -6, y: -7)
            }
        }
    }

    static let gold = Color(red: 1.0, green: 0.82, blue: 0.25)

    // A top-team match is tinted/outlined gold; a live match keeps its red accent.
    // Blockbuster (2 top) > live highlight > single-top > plain.
    private var rowFill: Color {
        if match.isBlockbuster { return Self.gold.opacity(0.16) }
        if highlight { return Color.white.opacity(0.14) }
        if match.hasTopTeam { return Self.gold.opacity(0.08) }
        return Color.white.opacity(0.07)
    }

    private var strokeColor: Color {
        if match.isBlockbuster { return Self.gold.opacity(0.9) }
        if highlight { return accent.opacity(0.7) }
        if match.hasTopTeam { return Self.gold.opacity(0.45) }
        return .clear
    }

    private var strokeWidth: CGFloat { match.isBlockbuster ? 2 : 1.5 }

    private func teamSide(name: String, badge: String?, alignment: HorizontalAlignment) -> some View {
        let isTop = alignment == .trailing ? match.homeIsTop : match.awayIsTop
        return HStack(spacing: 8) {
            if alignment == .leading { Badge(url: badge) }
            HStack(spacing: 3) {
                if isTop && alignment == .leading {
                    Text("⭐️").font(.system(size: 10))
                }
                Text(name)
                    .font(.system(size: 14, weight: isTop ? .bold : .semibold))
                    .foregroundColor(isTop ? Self.gold : .white)
                    .lineLimit(2)
                    .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
                if isTop && alignment == .trailing {
                    Text("⭐️").font(.system(size: 10))
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
            if alignment == .trailing { Badge(url: badge) }
        }
        .frame(maxWidth: .infinity)
    }

    /// Goal scorers, home on the left (⚽️) and away on the right, with minutes.
    @ViewBuilder
    private var scorersLine: some View {
        if !homeScorers.isEmpty || !awayScorers.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                scorerColumn(homeScorers,
                             missing: max(0, (match.homeScore ?? 0) - homeScorers.count),
                             alignment: .leading)
                Image(systemName: "soccerball")
                    .font(.system(size: 9))
                    .foregroundColor(.white.opacity(0.5))
                scorerColumn(awayScorers,
                             missing: max(0, (match.awayScore ?? 0) - awayScorers.count),
                             alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(.white.opacity(0.7))
        }
    }

    /// "Messi 90'" with a marker for penalty (P) / own goal (OG).
    private func scorerText(_ g: TimelineEvent) -> String {
        var s = "\(g.player ?? "—") \(g.minuteText)"
        switch g.detail {
        case "Penalty":   s += " (P)"
        case "Phản lưới": s += " (OG)"
        default: break
        }
        return s
    }

    private func scorerColumn(_ goals: [TimelineEvent], missing: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            ForEach(goals) { g in
                Text(scorerText(g))
                    .lineLimit(1)
            }
            // The free API often omits goal events — flag the gap instead of
            // letting the (incomplete) list look authoritative.
            if missing > 0 {
                Text("+\(missing) bàn chưa có tên")
                    .italic()
                    .foregroundColor(.white.opacity(0.4))
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
    }

    /// Yellow/red card tallies per side, shown only when any card exists.
    @ViewBuilder
    private var cardsLine: some View {
        if let tl = timeline, tl.totalYellow + tl.totalRed > 0 {
            HStack(spacing: 10) {
                cardBadges(yellow: tl.homeYellow, red: tl.homeRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                cardBadges(yellow: tl.awayYellow, red: tl.awayRed)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold))
        }
    }

    @ViewBuilder
    private func cardBadges(yellow: Int, red: Int) -> some View {
        HStack(spacing: 5) {
            if yellow > 0 {
                Label("\(yellow)", systemImage: "rectangle.portrait.fill")
                    .foregroundColor(Color(red: 1.0, green: 0.82, blue: 0.0))
            }
            if red > 0 {
                Label("\(red)", systemImage: "rectangle.portrait.fill")
                    .foregroundColor(Color(red: 0.9, green: 0.15, blue: 0.15))
            }
        }
        .labelStyle(.titleAndIcon)
    }

    /// Stage · venue · attendance — extra context pulled from the API.
    @ViewBuilder
    private var metaLine: some View {
        let parts = [match.stageLabel, match.venueLine, match.crowdLine].compactMap { $0 }
        if !parts.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 8))
                Text(parts.joined(separator: "  ·  "))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(.white.opacity(0.45))
            .padding(.leading, 2)
        }
    }

    private var statusChip: some View {
        HStack(spacing: 4) {
            if match.state == .live {
                Circle().fill(Color.red).frame(width: 6, height: 6)
            }
            Text(match.statusLabel)
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundColor(match.state == .live ? .red : .white.opacity(0.55))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(match.state == .live ? Color.red.opacity(0.18) : Color.white.opacity(0.08)))
    }
}
