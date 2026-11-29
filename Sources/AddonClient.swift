import Foundation

enum AddonError: LocalizedError {
    case invalidURL
    case badStatus(Int)
    case decoding

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "链接格式不正确"
        case .badStatus(let code): return "服务器返回 \(code)"
        case .decoding: return "返回数据无法解析"
        }
    }
}

final class AddonClient {
    static let shared = AddonClient()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 30
        config.httpAdditionalHeaders = [
            "User-Agent": "OrionPlayer/1.0 (iOS)",
            "Accept": "application/json"
        ]
        session = URLSession(configuration: config)
    }

    // MARK: URL helpers

    static func normalized(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.lowercased().hasPrefix("http") { value = "https://" + value }
        return value
    }

    static func baseURL(for manifestURL: String) -> URL? {
        guard let url = URL(string: normalized(manifestURL)) else { return nil }
        if url.lastPathComponent.lowercased() == "manifest.json" {
            return url.deletingLastPathComponent()
        }
        return url
    }

    private func encodePath(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~:@!$&'()*+,;="))) ?? value
    }

    private func request<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 18
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AddonError.badStatus(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AddonError.decoding
        }
    }

    // MARK: Endpoints

    func manifest(from urlString: String) async throws -> (AddonManifest, URL) {
        guard let url = URL(string: Self.normalized(urlString)) else { throw AddonError.invalidURL }
        let manifest = try await request(AddonManifest.self, from: url)
        guard let base = Self.baseURL(for: urlString) else { throw AddonError.invalidURL }
        return (manifest, base)
    }

    func catalog(base: URL, type: String, id: String) async throws -> [MetaItem] {
        let url = base
            .appendingPathComponent("catalog")
            .appendingPathComponent(type)
            .appendingPathComponent("\(encodePath(id)).json")
        let response = try await request(CatalogResponse.self, from: url)
        return response.metas ?? []
    }

    func catalog(base: URL, type: String, id: String, search query: String) async throws -> [MetaItem] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        let url = base
            .appendingPathComponent("catalog")
            .appendingPathComponent(type)
            .appendingPathComponent("\(encodePath(id))/search=\(encoded).json")
        let response = try await request(CatalogResponse.self, from: url)
        return response.metas ?? []
    }

    func meta(base: URL, type: String, id: String) async throws -> MetaItem? {
        let url = base
            .appendingPathComponent("meta")
            .appendingPathComponent(type)
            .appendingPathComponent("\(encodePath(id)).json")
        let response = try await request(MetaResponse.self, from: url)
        return response.meta
    }

    func streams(base: URL, type: String, id: String) async throws -> [StreamItem] {
        let url = base
            .appendingPathComponent("stream")
            .appendingPathComponent(type)
            .appendingPathComponent("\(encodePath(id)).json")
        let response = try await request(StreamResponse.self, from: url)
        return response.streams ?? []
    }
}
