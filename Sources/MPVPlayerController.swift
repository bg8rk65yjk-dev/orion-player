import Foundation
import UIKit
import Libmpv

/// mpv 的 Metal 渲染层，用于承载 gpu-next + MoltenVK 输出。
final class MPVMetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.sync { super.wantsExtendedDynamicRangeContent = newValue }
            }
        }
    }
}

struct MPVPropertyName {
    static let timePosition = "time-pos"
    static let duration = "duration"
    static let pause = "pause"
    static let sigPeak = "video-params/sig-peak"
    static let videoCodec = "video-codec"
    static let hwdecCurrent = "hwdec-current"
}

/// 基于 libmpv 的播放内核。相比 AVPlayer，它能吃 MKV、ISO 原盘、DTS/TrueHD、
/// ASS 特效字幕；杜比视界通过 libdovi + libplacebo 做 RPU 解析与 tone mapping。
final class MPVPlayerController: UIViewController {
    private var metalLayer = MPVMetalLayer()
    private var mpv: OpaquePointer?
    private let queue = DispatchQueue(label: "com.orion.mpv", qos: .userInitiated)

    private let fileURL: URL
    private let headers: [String: String]
    private let startAt: Double

    private var timer: Timer?
    private var pendingSeek: Double
    private var didSeek = false
    private var isShuttingDown = false

    var onProgress: ((Double, Double) -> Void)?
    var onEOF: (() -> Void)?
    var onError: ((String) -> Void)?

    init(url: URL, headers: [String: String] = [:], startAt: Double = 0) {
        self.fileURL = url
        self.headers = headers
        self.startAt = startAt
        self.pendingSeek = startAt
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        timer?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        metalLayer.frame = view.bounds
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        view.layer.addSublayer(metalLayer)

        setupMpv()
        load()
        startTimer()

        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        metalLayer.frame = view.bounds
    }

    // MARK: - Setup

    private func setupMpv() {
        mpv = mpv_create()
        guard let mpv else {
            onError?("mpv 初始化失败")
            return
        }

        checkError(mpv_request_log_messages(mpv, "no"))
        checkError(mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &metalLayer))
        checkError(mpv_set_option_string(mpv, "vo", "gpu-next"))
        checkError(mpv_set_option_string(mpv, "gpu-api", "vulkan"))
        checkError(mpv_set_option_string(mpv, "gpu-context", "moltenvk"))
        checkError(mpv_set_option_string(mpv, "hwdec", "videotoolbox"))
        checkError(mpv_set_option_string(mpv, "vo-hwdec", "auto-safe"))
        checkError(mpv_set_option_string(mpv, "subs-match-os-language", "yes"))
        checkError(mpv_set_option_string(mpv, "subs-fallback", "yes"))
        checkError(mpv_set_option_string(mpv, "keep-open", "yes"))
        checkError(mpv_set_option_string(mpv, "video-rotate", "no"))
        // HDR / 杜比视界：让 mpv 把广色域内容交给系统 EDR 显示
        checkError(mpv_set_option_string(mpv, "target-colorspace-hint", "yes"))
        checkError(mpv_set_option_string(mpv, "tone-mapping", "auto"))
        checkError(mpv_set_option_string(mpv, "alang", "zh,chi,eng,ja"))
        checkError(mpv_set_option_string(mpv, "slang", "zh,chi,eng"))

        if !headers.isEmpty {
            let fields = headers
                .map { "\($0.key): \($0.value)" }
                .joined(separator: ",")
            checkError(mpv_set_option_string(mpv, "http-header-fields", fields))
        }

        checkError(mpv_initialize(mpv))

        mpv_set_wakeup_callback(mpv, { ctx in
            guard let ctx else { return }
            let client = unsafeBitCast(ctx, to: MPVPlayerController.self)
            client.readEvents()
        }, UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()))
    }

    private func load() {
        command("loadfile", args: [fileURL.absoluteString, "replace"])
    }

    // MARK: - Public control

    func setPaused(_ paused: Bool) {
        setFlag(MPVPropertyName.pause, paused)
    }

    func togglePause() {
        setPaused(!(getFlag(MPVPropertyName.pause)))
    }

    func seek(to seconds: Double) {
        guard mpv != nil else { return }
        command("seek", args: ["\(seconds)", "absolute"])
    }

    func snapshot() -> (seconds: Double, duration: Double) {
        let position = getDouble(MPVPropertyName.timePosition)
        let total = getDouble(MPVPropertyName.duration)
        return (position.isFinite ? position : 0, total.isFinite ? total : 0)
    }

    func shutdown() {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        timer?.invalidate()
        timer = nil
        queue.sync {
            if let mpv {
                mpv_terminate_destroy(mpv)
            }
            self.mpv = nil
        }
    }

    // MARK: - Accessors

    private func getDouble(_ name: String) -> Double {
        guard let mpv else { return 0 }
        var data = Double()
        mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &data)
        return data
    }

    private func getFlag(_ name: String) -> Bool {
        guard let mpv else { return false }
        var data = Int64()
        mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &data)
        return data > 0
    }

    private func setFlag(_ name: String, _ value: Bool) {
        guard let mpv else { return }
        var data: Int32 = value ? 1 : 0
        mpv_set_property(mpv, name, MPV_FORMAT_FLAG, &data)
    }

    private func command(_ command: String, args: [String?] = []) {
        guard let mpv else { return }
        var cargs = makeCArgs(command, args).map { $0.flatMap { UnsafePointer<CChar>(strdup($0)) } }
        defer {
            for ptr in cargs where ptr != nil {
                free(UnsafeMutablePointer(mutating: ptr!))
            }
        }
        let status = mpv_command(mpv, &cargs)
        checkError(status)
    }

    private func makeCArgs(_ command: String, _ args: [String?]) -> [String?] {
        var strArgs = args
        strArgs.insert(command, at: 0)
        strArgs.append(nil)
        return strArgs
    }

    private func checkError(_ status: CInt) {
        if status < 0 {
            let message = String(cString: mpv_error_string(status))
            print("MPV API error: \(message)")
        }
    }

    // MARK: - Progress polling

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.mpv != nil else { return }
            let (position, total) = self.snapshot()
            if !self.didSeek, self.pendingSeek > 2, total > 0 {
                self.seek(to: self.pendingSeek)
                self.didSeek = true
            }
            self.onProgress?(position, total)
        }
    }

    // MARK: - Events

    private func readEvents() {
        queue.async { [weak self] in
            guard let self, let mpv = self.mpv else { return }
            while true {
                guard let event = mpv_wait_event(mpv, 0) else { break }
                if event.pointee.event_id == MPV_EVENT_NONE { break }

                switch event.pointee.event_id {
                case MPV_EVENT_FILE_LOADED:
                    if self.pendingSeek > 2 {
                        self.seek(to: self.pendingSeek)
                        self.didSeek = true
                    }
                case MPV_EVENT_END_FILE:
                    DispatchQueue.main.async {
                        if !self.isShuttingDown { self.onEOF?() }
                    }
                case MPV_EVENT_SHUTDOWN:
                    return
                default:
                    break
                }
            }
        }
    }

    @objc private func appDidEnterBackground() {
        pauseForBackground()
    }

    @objc private func appWillEnterForeground() {
        checkError(mpv_set_option_string(mpv, "vid", "auto"))
        setPaused(false)
    }

    private func pauseForBackground() {
        setPaused(true)
        checkError(mpv_set_option_string(mpv, "vid", "no"))
    }
}
