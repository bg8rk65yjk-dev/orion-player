import Foundation

// MARK: - 媒体源

enum SourceKind: String, Codable, CaseIterable {
    case webdav
    case emby
    case guangya

    var label: String {
        switch self {
        case .webdav: return "WebDAV"
        case .emby: return "Emby"
        case .guangya: return "光鸭云盘"
        }
    }

    var systemImage: String {
        switch self {
        case .webdav: return "externaldrive.connected.to.line.below"
        case .emby: return "play.tv"
        case .guangya: return "cloud.fill"
        }
    }
}

struct MediaSource: Codable, Identifiable, Hashable {
    var id: String
    var kind: SourceKind
    var name: String
    var baseURL: String
    var username: String
    var password: String
    var apiKey: String
    var isGuangya: Bool
    var accessToken: String? = nil
    var refreshToken: String? = nil

    init(kind: SourceKind, name: String, baseURL: String, username: String = "", password: String = "", apiKey: String = "", isGuangya: Bool = false) {
        self.id = UUID().uuidString
        self.kind = kind
        self.name = name
        self.baseURL = MediaSource.normalize(baseURL)
        self.username = username
        self.password = password
        self.apiKey = apiKey
        self.isGuangya = isGuangya
    }

    static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return value }
        if !value.lowercased().hasPrefix("http") {
            value = "https://" + value
        }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

// MARK: - 刮削结果

struct ScrapedInfo: Codable, Hashable {
    var metaID: String
    var title: String
    var poster: String?
    var year: String?
    var overview: String?
    var type: String
    var addedAt: Date? = nil

    var posterURL: URL? { poster.flatMap { URL(string: $0) } }
}

// MARK: - 设置

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var danmakuEnabled: Bool {
        didSet { UserDefaults.standard.set(danmakuEnabled, forKey: "orion.danmaku.enabled") }
    }
    @Published var danmakuAppId: String {
        didSet { UserDefaults.standard.set(danmakuAppId, forKey: "orion.danmaku.appid") }
    }
    @Published var danmakuAppSecret: String {
        didSet { UserDefaults.standard.set(danmakuAppSecret, forKey: "orion.danmaku.secret") }
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["orion.danmaku.enabled": true])
        danmakuEnabled = defaults.bool(forKey: "orion.danmaku.enabled")
        danmakuAppId = defaults.string(forKey: "orion.danmaku.appid") ?? ""
        danmakuAppSecret = defaults.string(forKey: "orion.danmaku.secret") ?? ""
    }

    var danmakuReady: Bool {
        !danmakuAppId.isEmpty && !danmakuAppSecret.isEmpty
    }
}

// MARK: - 媒体源存储

@MainActor
final class SourceStore: ObservableObject {
    static let shared = SourceStore()

    @Published private(set) var sources: [MediaSource] = []

    private let key = "orion.media.sources"

    private init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([MediaSource].self, from: data) else { return }
        sources = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func add(_ source: MediaSource) {
        sources.append(source)
        persist()
    }

    func update(_ source: MediaSource) {
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
        persist()
    }

    func remove(_ source: MediaSource) {
        sources.removeAll { $0.id == source.id }
        persist()
    }
}

// MARK: - 刮削映射存储

@MainActor
final class ScrapeStore: ObservableObject {
    static let shared = ScrapeStore()

    @Published private(set) var map: [String: ScrapedInfo] = [:]

    private let key = "orion.scrape.map"

    private init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: ScrapedInfo].self, from: data) else { return }
        map = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func info(for sourceID: String, path: String) -> ScrapedInfo? {
        map["\(sourceID)|\(path)"]
    }

    func set(_ info: ScrapedInfo?, for sourceID: String, path: String) {
        let key = "\(sourceID)|\(path)"
        if var info {
            if info.addedAt == nil { info.addedAt = Date() }
            map[key] = info
        } else {
            map.removeValue(forKey: key)
        }
        persist()
    }

    func remove(sourceID: String, path: String) {
        map.removeValue(forKey: "\(sourceID)|\(path)")
        persist()
    }

    var items: [ScrapedItem] {
        map.compactMap { key, info in
            let parts = key.split(separator: "|", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return ScrapedItem(sourceID: String(parts[0]), path: String(parts[1]), info: info)
        }
        .sorted { ($0.info.addedAt ?? .distantPast) > ($1.info.addedAt ?? .distantPast) }
    }
}


struct ScrapedItem: Identifiable {
    let sourceID: String
    let path: String
    let info: ScrapedInfo

    var id: String { "\(sourceID)|\(path)" }

    var isMovie: Bool { info.type == "movie" }
}

