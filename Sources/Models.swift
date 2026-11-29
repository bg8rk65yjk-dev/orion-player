import Foundation

// MARK: - Addon manifest (Stremio addon protocol)

struct ExtraDef: Codable, Hashable {
    let name: String
    let isRequired: Bool?
    let options: [String]?
}

struct CatalogRef: Codable, Hashable {
    let type: String
    let id: String
    let name: String?
    let extra: [ExtraDef]?

    var key: String { "\(type)/\(id)" }
    var displayName: String { name ?? id }
    var supportsSearch: Bool {
        guard let extra else { return false }
        return extra.contains { $0.name == "search" }
    }
}

struct ResourceDef: Codable {
    let name: String
    let types: [String]?
}

struct AddonManifest: Codable {
    let id: String?
    let name: String?
    let version: String?
    let description: String?
    let types: [String]?
    let resources: [ResourceDef]?
    let catalogs: [CatalogRef]?

    var displayName: String { name ?? id ?? "未命名扩展" }

    func provides(_ resource: String) -> Bool {
        guard let resources else { return false }
        return resources.contains { $0.name == resource }
    }
}

// MARK: - Meta

struct MetaItem: Codable, Identifiable, Hashable {
    let id: String
    let type: String
    let name: String
    let poster: String?
    let background: String?
    let logo: String?
    let description: String?
    let releaseInfo: String?
    let imdbRating: String?
    let runtime: String?
    let genres: [String]?
    let videos: [VideoItem]?

    var posterURL: URL? { poster.flatMap { URL(string: $0) } }
    var backgroundURL: URL? { background.flatMap { URL(string: $0) } }

    static func == (lhs: MetaItem, rhs: MetaItem) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct VideoItem: Codable, Identifiable, Hashable {
    let id: String
    let title: String?
    let season: Int?
    let episode: Int?
    let released: String?
    let thumbnail: String?
    let overview: String?

    var thumbnailURL: URL? { thumbnail.flatMap { URL(string: $0) } }
    var episodeLabel: String {
        if let season, let episode { return "S\(season)E\(episode)" }
        return title ?? ""
    }
}

// MARK: - Streams

struct BehaviorHints: Codable {
    let filename: String?
    let videoSize: Int64?
    let bingeGroup: String?
}

struct StreamItem: Codable, Identifiable {
    let name: String?
    let title: String?
    let description: String?
    let url: String?
    let infoHash: String?
    let fileIdx: Int?
    let behaviorHints: BehaviorHints?

    var id: String {
        [url ?? "", infoHash ?? "", title ?? "", name ?? ""].joined(separator: "|")
    }
    var playableURL: URL? {
        guard let url, url.hasPrefix("http://") || url.hasPrefix("https://") else { return nil }
        return URL(string: url)
    }
    var sizeLabel: String? {
        guard let bytes = behaviorHints?.videoSize else { return nil }
        let gb = Double(bytes) / 1_073_741_824
        return String(format: "%.2f GB", gb)
    }
}

struct StreamResponse: Codable { let streams: [StreamItem]? }
struct MetaResponse: Codable { let meta: MetaItem? }
struct CatalogResponse: Codable { let metas: [MetaItem]? }

// MARK: - UI models

struct StreamSource: Identifiable {
    let id = UUID()
    let addonName: String
    let stream: StreamItem
}

struct CatalogRow: Identifiable {
    let id: String
    let addonName: String
    let title: String
    let type: String
    let catalogId: String
    let metas: [MetaItem]
}
