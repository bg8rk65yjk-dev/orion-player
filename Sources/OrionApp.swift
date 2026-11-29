import SwiftUI
import AVFoundation

@main
struct OrionApp: App {
    @StateObject private var addonStore = AddonStore.shared
    @StateObject private var library = LibraryStore.shared

    init() {
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(addonStore)
                .environmentObject(library)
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
