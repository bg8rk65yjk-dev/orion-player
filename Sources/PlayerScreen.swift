import SwiftUI
import UIKit

struct PlayerScreen: View {
    let source: StreamSource
    let title: String
    let contentID: String
    let startAt: Double
    var httpHeaders: [String: String] = [:]

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var position: Double = 0
    @State private var duration: Double = 0
    @State private var finished = false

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
                    },
                    onFinish: {
                        finished = true
                        dismiss()
                    }
                )
                .ignoresSafeArea()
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
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()
            }
        }
        .statusBarHidden(true)
        .onDisappear {
            let seconds = finished ? 0 : position
            if seconds > 1, duration > 0 {
                library.updateProgress(id: contentID, seconds: seconds, duration: duration)
            }
        }
    }

    private var timeText: String {
        let total = duration > 0 ? duration : 0
        return "\(format(position)) / \(format(total))"
    }

    private func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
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
