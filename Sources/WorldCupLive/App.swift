import SwiftUI

@main
struct WorldCupLiveApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onAppear { store.start() }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 1320, height: 860)
    }
}
