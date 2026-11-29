import Foundation
import UIKit
import Libmpv

final class MPVMetalLayer: CAMetalLayer {
    // MoltenVK 会短暂把 drawableSize 设成 1x1，导致闪烁/黑屏
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    // HDR / 杜比视界：必须在主线程切换 EDR
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue }
            }
        }
    }
}

final class MPVPlayerController: UIViewController {
    private var mpv: OpaquePointer!
    private var layer = MPVMetalLayer()
    private var timer: Timer?

    private let url: URL
    private let headers: [String: String]
    private let startAt: Double

    var onProgress: ((Double, Double) -> Void)?
    var onEOF: (() -> Void)?
    private var didFinish = false

    init(url: URL, headers: [String: String], startAt: Double) {
        self.url = url
        self.headers = headers
        self.startAt = startAt
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        timer?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        layer.frame = view.bounds
        layer.contentsScale = UIScreen.main.nativeScale
        layer.framebufferOnly = true
        layer.backgroundColor = UIColor.black.cgColor
        view.layer.addSublayer(layer)

        setupMpv()
        loadFile()
        startTimer()

        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = view.bounds
        CATransaction.commit()
    }

    // MARK: - mpv

    private func setupMpv() {
        mpv = mpv_create()
        guard mpv != nil else {
            print("[Orion] mpv_create failed")
            return
        }

        check(mpv_request_log_messages(mpv, "warn"))
        check(mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &layer))
        check(mpv_set_option_string(mpv, "vo", "gpu-next"))
        check(mpv_set_option_string(mpv, "gpu-api", "vulkan"))
        check(mpv_set_option_string(mpv, "gpu-context", "moltenvk"))
        check(mpv_set_option_string(mpv, "hwdec", "videotoolbox"))
        check(mpv_set_option_string(mpv, "target-colorspace-hint", "yes"))
        check(mpv_set_option_string(mpv, "subs-match-os-language", "yes"))
        check(mpv_set_option_string(mpv, "subs-fallback", "yes"))
        check(mpv_set_option_string(mpv, "audio-fallback-to-null", "yes"))

        check(mpv_initialize(mpv))
    }

    private func loadFile() {
        guard mpv != nil else { return }

        if !headers.isEmpty {
            let fields = headers.map { "\($0.key): \($0.value)" }.joined(separator: ",")
            _ = mpv_set_property_string(mpv, "http-header-fields", fields)
        }

        var args: [String?] = [url.absoluteString, "replace"]
        if startAt > 1 {
            args.append("start=\(String(format: "%.1f", startAt))")
        }
        command("loadfile", args: args)
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.mpv != nil else { return }
            let pos = self.getDouble("time-pos")
            let dur = self.getDouble("duration")
            if dur > 0 {
                self.onProgress?(pos, dur)
            }
            if self.getFlag("eof-reached"), !self.didFinish {
                self.didFinish = true
                self.onEOF?()
            }
        }
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        guard let mpv else { return }
        self.mpv = nil
        mpv_command_string(mpv, "quit")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) {
            mpv_terminate_destroy(mpv)
        }
    }

    // MARK: - properties

    private func getDouble(_ name: String) -> Double {
        guard mpv != nil else { return 0 }
        var value = Double()
        mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value)
        return value
    }

    private func getFlag(_ name: String) -> Bool {
        guard mpv != nil else { return false }
        var value: Int32 = 0
        mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &value)
        return value > 0
    }

    private func command(_ name: String, args: [String?] = []) {
        guard let mpv else { return }
        var all: [String?] = [name]
        all.append(contentsOf: args)
        all.append(nil)
        var cArgs = all.map { $0.flatMap { UnsafePointer<CChar>(strdup($0)) } }
        defer {
            for pointer in cArgs where pointer != nil {
                free(UnsafeMutablePointer(mutating: pointer!))
            }
        }
        check(mpv_command(mpv, &cArgs))
    }

    private func check(_ status: CInt) {
        if status < 0 {
            print("[Orion] mpv error: \(String(cString: mpv_error_string(status)))")
        }
    }

    // MARK: - lifecycle

    @objc private func appDidEnterBackground() {
        guard mpv != nil else { return }
        _ = mpv_set_property_string(mpv, "pause", "yes")
        _ = mpv_set_property_string(mpv, "vid", "no")
    }

    @objc private func appWillEnterForeground() {
        guard mpv != nil else { return }
        _ = mpv_set_property_string(mpv, "vid", "auto")
        _ = mpv_set_property_string(mpv, "pause", "no")
    }
}
