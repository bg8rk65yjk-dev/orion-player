import SwiftUI
import UIKit

struct PlayerScreen: View {
    let source: StreamSource
    let title: String
    let contentID: String
    let startAt: Double
    var httpHeaders: [String: String] = [:]
    var danmakuKeyword: String? = nil
    var danmakuEpisode: Int? = nil
    var danmakuIsEpisode: Bool = false

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var position: Double = 0
    @State private var duration: Double = 0
    @State private var finished = false
    @State private var anchorDate = Date()

    @State private var comments: [DanmakuComment] = []
    @State private var danmakuOn = AppSettings.shared.danmakuEnabled
    @State private var danmakuError: String?
    @State private var loadingDanmaku = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let url = source.stream.playableURL {
                MPVPlayerRepresentable(
                    url: url,
                    headers: httpHeaders,
                    startAt: startAt,
                    onProgress: { pos, total in
                        position = pos
                        duration = total
                        anchorDate = Date()
                    },
                    onFinish: {
                        finished = true
                        dismiss()
                    }
                )
                .ignoresSafeArea()

                if danmakuOn && !comments.isEmpty {
                    DanmakuOverlay(comments: comments, position: position, anchorDate: anchorDate, playing: true)
                        .ignoresSafeArea()
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text("这个源只提供了 infoHash，mpv 也无法直接播放。\n需要 debrid 服务解析成直链，或在扩展里换成带直链的源。")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }

            VStack {
                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.footnote).lineLimit(1)
                        Text(timeText).font(.caption2).foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        toggleDanmaku()
                    } label: {
                        Image(systemName: danmakuOn ? "text.bubble.fill" : "text.bubble")
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                            .foregroundStyle(danmakuOn ? .orange : .white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if let danmakuError {
                    Text(danmakuError)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.top, 4)
                }

                Spacer()
            }
        }
        .statusBarHidden(true)
        .task { await loadDanmakuIfNeeded() }
        .onDisappear {
            let seconds = finished ? 0 : position
            if seconds > 1, duration > 0 {
                library.updateRemoteProgress(id: contentID, name: title, seconds: seconds, duration: duration)
            }
        }
    }

    private var timeText: String {
        "\(format(position)) / \(format(duration))"
    }

    private func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    @MainActor
    private func toggleDanmaku() {
        danmakuOn.toggle()
        AppSettings.shared.danmakuEnabled = danmakuOn
        if danmakuOn && comments.isEmpty {
            Task { await loadDanmakuIfNeeded() }
        }
    }

    @MainActor
    private func loadDanmakuIfNeeded() async {
        guard danmakuOn, comments.isEmpty, !loadingDanmaku else { return }
        guard AppSettings.shared.danmakuReady else {
            danmakuError = "填了弹弹play AppId/AppSecret 才能拉弹幕（设置 → 弹幕）"
            return
        }
        let keyword = (danmakuKeyword ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }

        loadingDanmaku = true
        danmakuError = nil
        defer { loadingDanmaku = false }

        do {
            let parsed = MetadataSearch.parse(filename: keyword)
            let searchKeyword = parsed.title.isEmpty ? keyword : parsed.title
            let episode = danmakuEpisode ?? parsed.episode
            let isEpisode = danmakuIsEpisode || parsed.isEpisode
            comments = try await DanmakuService.fetch(keyword: searchKeyword, episode: episode, isEpisode: isEpisode)
        } catch {
            danmakuError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct MPVPlayerRepresentable: UIViewControllerRepresentable {
    let url: URL
    let headers: [String: String]
    let startAt: Double
    let onProgress: (Double, Double) -> Void
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> MPVPlayerController {
        let controller = MPVPlayerController(url: url, headers: headers, startAt: startAt)
        controller.onProgress = onProgress
        controller.onEOF = onFinish
        return controller
    }

    func updateUIViewController(_ uiViewController: MPVPlayerController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: MPVPlayerController, coordinator: ()) {
        uiViewController.shutdown()
    }
}
