import SwiftUI
import AVKit
import AVFoundation

struct PlayerScreen: View {
    let source: StreamSource
    let title: String
    let contentID: String
    let startAt: Double

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PlaybackModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player = model.player {
                PlayerViewControllerRepresentable(player: player)
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("正在载入…").font(.footnote).foregroundStyle(.secondary)
                }
            }

            if let error = model.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                    Text(error).font(.callout).multilineTextAlignment(.center).padding(.horizontal, 32)
                    Button("关闭") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    Text(title).font(.footnote).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Color.clear.frame(width: 36, height: 36)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                Spacer()
            }
        }
        .onAppear {
            if let url = source.stream.playableURL {
                model.start(url: url, startAt: startAt)
            } else {
                model.errorMessage = "这个源只有 infoHash，需要 debrid 或内置 torrent 引擎才能播放。"
            }
        }
        .onDisappear {
            let progress = model.snapshot()
            if progress.seconds > 0 {
                library.updateProgress(id: contentID, seconds: progress.seconds, duration: progress.duration)
            }
            model.stop()
        }
    }
}

private struct PlayerViewControllerRepresentable: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.entersFullScreenWhenPlaybackBegins = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.player = player
    }
}

@MainActor
final class PlaybackModel: ObservableObject {
    @Published var player: AVPlayer?
    @Published var errorMessage: String?

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var lastSeconds: Double = 0
    private var lastDuration: Double = 0

    func start(url: URL, startAt: Double) {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        self.player = player

        if startAt > 2 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 5, preferredTimescale: 1000),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            self.lastSeconds = time.seconds.isFinite ? time.seconds : 0
            if let duration = player.currentItem?.duration.seconds, duration.isFinite {
                self.lastDuration = duration
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.lastSeconds = 0
        }

        player.play()

        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if item.status == .failed {
                self.errorMessage = "无法播放这个源。常见原因：服务器拒绝直连、链接需要 debrid 解析，或容器格式（如 MKV）系统内核不支持。\n\n\(item.error?.localizedDescription ?? "")"
            } else if let duration = player.currentItem?.duration.seconds, duration.isFinite {
                self.lastDuration = duration
            }
        }
    }

    func snapshot() -> (seconds: Double, duration: Double) {
        let seconds = player?.currentTime().seconds ?? lastSeconds
        let duration = player?.currentItem?.duration.seconds ?? lastDuration
        return (
            seconds.isFinite ? max(0, seconds) : lastSeconds,
            duration.isFinite ? max(0, duration) : lastDuration
        )
    }

    func stop() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player?.pause()
    }
}
