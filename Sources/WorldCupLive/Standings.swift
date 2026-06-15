import SwiftUI

/// Group-stage standings — one card per group (A–L) in a wide grid, so the operator
/// sees every table at once with minimal scrolling. Data comes from openfootball
/// fixtures (computed in `Standings.table`); crests are overlaid from TheSportsDB.
struct StandingsView: View {
    let fixtures: [OFFixture]
    let badges: [String: String]

    private var groups: [String] { Standings.groups(fixtures) }

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 16)]

    var body: some View {
        if groups.isEmpty {
            Text("Chưa có dữ liệu bảng đấu.")
                .foregroundColor(.white.opacity(0.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(groups, id: \.self) { g in
                        groupCard(g)
                    }
                }
                .padding(20)
            }
        }
    }

    private func groupCard(_ group: String) -> some View {
        let rows = Standings.table(group: group, fixtures: fixtures)
        return VStack(alignment: .leading, spacing: 6) {
            Text(group.replacingOccurrences(of: "Group", with: "Bảng"))
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .foregroundColor(.cyan)
                .padding(.bottom, 2)

            headerRow
            ForEach(Array(rows.enumerated()), id: \.element.id) { idx, r in
                teamRow(r, rank: idx + 1, advancing: idx < 2)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Text("#").frame(width: 20, alignment: .leading)
            Text("Đội").frame(maxWidth: .infinity, alignment: .leading)
            Group {
                Text("Tr").frame(width: 24)
                Text("HS").frame(width: 30)
                Text("Đ").frame(width: 26)
            }
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundColor(.white.opacity(0.4))
    }

    private func teamRow(_ r: StandingRow, rank: Int, advancing: Bool) -> some View {
        HStack(spacing: 0) {
            Text("\(rank)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(advancing ? .green : .white.opacity(0.5))
                .frame(width: 20, alignment: .leading)
            Badge(url: badges[normalizeTeam(r.team)], size: 18)
            Text(r.team)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                Text("\(r.played)").frame(width: 24)
                Text(r.gd > 0 ? "+\(r.gd)" : "\(r.gd)").frame(width: 30)
                Text("\(r.points)").fontWeight(.heavy).frame(width: 26)
            }
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.85))
            .monospacedDigit()
        }
        .padding(.vertical, 3)
        .background(
            advancing ? RoundedRectangle(cornerRadius: 6).fill(Color.green.opacity(0.10)) : nil
        )
    }
}
