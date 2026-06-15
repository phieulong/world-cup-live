import SwiftUI

/// Lightweight async image with in-memory cache, since AsyncImage refetches on every redraw.
struct Badge: View {
    let url: String?
    var size: CGFloat = 34

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    Circle().fill(Color.white.opacity(0.08))
                    Image(systemName: "shield.fill")
                        .foregroundColor(.white.opacity(0.25))
                        .font(.system(size: size * 0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, let u = URL(string: url) else { return }
        if let cached = BadgeCache.shared.image(for: url) {
            image = cached
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: u)
            if let img = NSImage(data: data) {
                BadgeCache.shared.set(img, for: url)
                image = img
            }
        } catch {}
    }
}

final class BadgeCache {
    static let shared = BadgeCache()
    private var store: [String: NSImage] = [:]
    func image(for key: String) -> NSImage? { store[key] }
    func set(_ img: NSImage, for key: String) { store[key] = img }
}
