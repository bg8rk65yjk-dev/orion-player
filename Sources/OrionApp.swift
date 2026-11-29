import SwiftUI
import AVFoundation

@main
struct OrionApp: App {
    @StateObject private var addonStore = AddonStore.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var sourceStore = SourceStore.shared
    @StateObject private var scrapeStore = ScrapeStore.shared
    @StateObject private var settings = AppSettings.shared

    init() {
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(addonStore)
                .environmentObject(library)
                .environmentObject(sourceStore)
                .environmentObject(scrapeStore)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
                .task {
                    await addonStore.seedDefaultsIfNeeded()
                }
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            print("audio session error: \(error)")
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }

            SourcesView()
                .tabItem { Label("源", systemImage: "externaldrive.connected.to.line.below") }

            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }

            LibraryView()
                .tabItem { Label("媒体库", systemImage: "bookmark.fill") }

            AddonSettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .tint(.orange)
    }
}
