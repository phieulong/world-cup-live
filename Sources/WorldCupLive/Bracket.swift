import SwiftUI

/// Knockout bracket — two mirrored halves feeding the Final in the centre.
/// Structure is read from openfootball match numbers (no hard-coded pairings beyond
/// the apex), so it adapts if the data shifts. Team refs ("W74", "1A") resolve to
/// real names as results arrive (see `Bracket.resolve`).
///
/// Apex wiring (from the data):
///   Final(104)=W101 vs W102 · SF1(101)=W97 vs W98 · SF2(102)=W99 vs W100
///   → left half feeds SF1 (QF 97,98); right half feeds SF2 (QF 99,100).
struct BracketView: View {
    let fixtures: [OFFixture]

    @State private var zoom: CGFloat = 1.0
    @State private var hovering = false
    @State private var natural: CGSize = .zero    // unscaled tree size, for scroll bounds
    private let zoomRange: ClosedRange<CGFloat> = 0.4...2.0

    private var byNum: [Int: OFFixture] { Bracket.byNum(fixtures) }

    /// Match numbers feeding a given match, in order (parsed from its W-refs).
    private func feeders(of num: Int) -> [Int] {
        guard let f = byNum[num] else { return [] }
        return [f.team1, f.team2].compactMap { ref in
            ref.hasPrefix("W") ? Int(ref.dropFirst()) : nil
        }
    }

    /// Recursively collect the column of match-numbers at a given depth below `root`.
    /// depth 0 = [root]; depth 1 = its feeders; etc.
    private func column(root: Int, depth: Int) -> [Int] {
        if depth == 0 { return [root] }
        return feeders(of: root).flatMap { column(root: $0, depth: depth - 1) }
    }

    var body: some View {
        if byNum[104] == nil {
            Text("Chưa có sơ đồ vòng loại trực tiếp.")
                .foregroundColor(.white.opacity(0.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .center, spacing: 14) {
                    // LEFT half: deepest round (R32) → … → SF1. Final feeds via SF 101.
                    branch(rootSF: 101, depthsOutToIn: true)
                    centre
                    // RIGHT half: SF2 → … → R32, mirrored.
                    branch(rootSF: 102, depthsOutToIn: false)
                }
                .padding(24)
                .background(GeometryReader { g in
                    Color.clear.onAppear { natural = g.size }
                        .onChange(of: g.size) { natural = $0 }
                })
                .scaleEffect(zoom, anchor: .topLeading)
                // scaleEffect doesn't change layout bounds; pin an explicit frame so
                // the ScrollView's content size (and scrollbars) follow the zoom.
                .frame(width: natural.width * zoom, height: natural.height * zoom,
                       alignment: .topLeading)
            }
            .onHover { hovering = $0 }
            // Ctrl + scroll-wheel zooms (macOS has no SwiftUI scroll hook; tap NSEvent).
            .background(ScrollZoomCatcher(enabled: hovering) { delta in
                let next = zoom * (1 + delta * 0.01)
                zoom = min(max(next, zoomRange.lowerBound), zoomRange.upperBound)
            })
            .overlay(alignment: .bottomTrailing) { zoomControls }
        }
    }

    /// Zoom readout + reset, so the control is discoverable without the gesture.
    private var zoomControls: some View {
        HStack(spacing: 8) {
            Button { zoom = max(zoom - 0.1, zoomRange.lowerBound) } label: { Image(systemName: "minus") }
            Text("\(Int(zoom * 100))%")
                .font(.system(size: 11, weight: .bold)).monospacedDigit()
                .frame(width: 44)
            Button { zoom = min(zoom + 0.1, zoomRange.upperBound) } label: { Image(systemName: "plus") }
            Button { zoom = 1.0 } label: { Image(systemName: "arrow.counterclockwise") }
        }
        .buttonStyle(.plain)
        .foregroundColor(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
        .padding(16)
        .help("Ctrl + cuộn chuột để phóng to/thu nhỏ")
    }

    /// One half of the tree. `rootSF` is the semi-final match number for this side.
    /// Columns from outermost (R32) to the SF, or reversed for the right half.
    @ViewBuilder
    private func branch(rootSF: Int, depthsOutToIn leftSide: Bool) -> some View {
        // Depth from the SF: 0=SF, 1=QF, 2=R16, 3=R32.
        let depths = [3, 2, 1, 0]
        let ordered = leftSide ? depths : depths.reversed().map { $0 }
        HStack(alignment: .center, spacing: 14) {
            ForEach(ordered, id: \.self) { d in
                let nums = column(root: rootSF, depth: d)
                VStack(spacing: 10) {
                    ForEach(nums, id: \.self) { n in slot(n) }
                }
            }
        }
    }

    private var centre: some View {
        VStack(spacing: 16) {
            Text("🏆 CHUNG KẾT")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .foregroundColor(Self.gold)
            slot(104, big: true)
            Text("Tranh hạng 3")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white.opacity(0.5))
            slot(103)
        }
        .frame(width: 220)
    }

    static let gold = Color(red: 1.0, green: 0.82, blue: 0.25)

    /// One bracket cell: two (resolved) team names, score if played, winner bold.
    @ViewBuilder
    private func slot(_ num: Int, big: Bool = false) -> some View {
        if let f = byNum[num] {
            let t1 = Bracket.resolve(f.team1, byNum: byNum, fixtures: fixtures)
            let t2 = Bracket.resolve(f.team2, byNum: byNum, fixtures: fixtures)
            VStack(spacing: 3) {
                teamLine(t1, score: f.ft1, isWinner: f.winner == f.team1 && f.played)
                Divider().background(Color.white.opacity(0.12))
                teamLine(t2, score: f.ft2, isWinner: f.winner == f.team2 && f.played)
            }
            .padding(.vertical, 7).padding(.horizontal, 9)
            .frame(width: big ? 200 : 168)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(big ? Self.gold.opacity(0.14) : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(big ? Self.gold.opacity(0.8) : Color.clear, lineWidth: 1.5))
        }
    }

    private func teamLine(_ name: String, score: Int?, isWinner: Bool) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 11, weight: isWinner ? .heavy : .medium))
                .foregroundColor(isWinner ? Self.gold : .white.opacity(0.9))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let s = score {
                Text("\(s)")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(.white)
                    .monospacedDigit()
            }
        }
    }
}

/// Bridges AppKit scroll-wheel events to SwiftUI: macOS gives SwiftUI no scroll hook,
/// so we install a local NSEvent monitor and report Ctrl+scroll deltas. Only fires
/// while `enabled` (the bracket is hovered), so it doesn't hijack other scroll views.
struct ScrollZoomCatcher: NSViewRepresentable {
    var enabled: Bool
    var onZoom: (CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        context.coordinator.onZoom = onZoom
        context.coordinator.enabled = enabled
        context.coordinator.install()
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onZoom = onZoom
        context.coordinator.enabled = enabled
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var onZoom: ((CGFloat) -> Void)?
        var enabled = false
        private var monitor: Any?

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.enabled, event.modifierFlags.contains(.control) else { return event }
                // precise (trackpad) vs line (mouse wheel) deltas differ wildly in scale.
                let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 3
                if dy != 0 { self.onZoom?(dy) }
                return nil   // consume: don't also scroll the view
            }
        }

        func remove() {
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        }

        deinit { remove() }
    }
}
