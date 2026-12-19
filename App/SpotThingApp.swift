import SwiftUI

@main
struct SpotThingApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var player = Player { url in
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
    @State private var showingAbout = false

    var body: some Scene {
        Window("spot-thing", id: "player") {
            ContentView(player: player, showingAbout: $showingAbout)
                .onAppear { player.start() }
                .onReceive(DistributedNotificationCenter.default()
                    .publisher(for: SpotifyApp.playbackChanged)
                    .receive(on: RunLoop.main)
                ) { _ in player.spotifyAppChanged() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 560, height: 315)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About spot-thing") { showingAbout = true }
            }
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
