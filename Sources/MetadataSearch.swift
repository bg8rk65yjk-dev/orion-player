import Foundation

struct MetaSearchResult: Identifiable, Hashable {
    let id: String
    let title: String
    let poster: String?
    let year: String?
    let type: String

    var posterURL: URL? { poster.flatMap { URL(string: $0) } }
}

enum MetadataSearch {
    private static func encode(_ keyword: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return keyword.addingPercentEncoding(withAllowedCharacters: allowed) ?? keyword
    }

    static func search(_ keyword: String) async -> [MetaSearchResult] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let encoded = encode(trimmed)

        // IMDb 建议接口对中文片名友好，优先用它
        let imdb = await imdbSearch(encoded: encoded)
        if !imdb.isEmpty { return imdb }

        async let movies = fetch(type: "movie", encoded: encoded)
        async let series = fetch(type: "series", encoded: encoded)
        let combined = (await movies) + (await series)
        return combined
    }

    private static func imdbSearch(encoded: String) async -> [MetaSearchResult] {
        guard let url = URL(string: "https://v3.sg.media-imdb.com/suggestion/x/\(encoded).json") else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["d"] as? [[String: Any]] else { return [] }

        var results: [MetaSearchResult] = []
        for item in list {
            guard let id = item["id"] as? String, id.hasPrefix("tt") else { continue }
            guard let title = item["l"] as? String else { continue }
            let qid = item["qid"] as? String ?? ""
            let type: String
            if qid == "movie" || qid == "tvMovie" {
                type = "movie"
            } else if qid.contains("Series") || qid == "tvMiniSeries" {
                type = "series"
            } else {
                continue
            }
            let year = (item["y"] as? Int).map(String.init)
            let image = (item["i"] as? [String: Any])?["imageUrl"] as? String
            results.append(MetaSearchResult(id: id, title: title, poster: image, year: year, type: type))
        }
        return results
    }

    private static func fetch(type: String, encoded: String) async -> [MetaSearchResult] {
        guard let url = URL(string: "https://v3-cinemeta.strem.io/catalog/\(type)/top/search=\(encoded).json") else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return [] }

        struct Catalog: Decodable {
            struct M: Decodable {
                let id: String
                let name: String
                let poster: String?
                let releaseInfo: String?
            }
            let metas: [M]?
        }

        guard let decoded = try? JSONDecoder().decode(Catalog.self, from: data) else { return [] }
        return (decoded.metas ?? []).map {
            MetaSearchResult(id: $0.id, title: $0.name, poster: $0.poster, year: $0.releaseInfo, type: type)
        }
    }

    static func overview(type: String, id: String) async -> String? {
        guard let url = URL(string: "https://v3-cinemeta.strem.io/meta/\(type)/\(id).json") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        struct Response: Decodable {
            struct M: Decodable { let description: String? }
            let meta: M?
        }
        return (try? JSONDecoder().decode(Response.self, from: data))?.meta?.description
    }

    // MARK: - 文件名解析

    struct ParsedName {
        let title: String
        let year: String?
        let season: Int?
        let episode: Int?
        let isEpisode: Bool
    }

    static func parse(filename: String) -> ParsedName {
        var base = (filename as NSString).deletingPathExtension

        // 去掉常见发布组后缀
        let bracketPattern = #"\[\s*[^\]]*\]"#
        base = base.replacingOccurrences(of: bracketPattern, with: " ", options: .regularExpression)
        base = base.replacingOccurrences(of: #"\s*-\s*[A-Za-z0-9]{2,}$"#, with: "", options: .regularExpression)

        // 年份
        var year: String?
        if let match = base.range(of: #"((19|20)\d{2})"#, options: .regularExpression) {
            year = String(base[match])
            base = base.replacingCharacters(in: match, with: " ")
        }

        // 季集
        var season: Int?
        var episode: Int?
        var isEpisode = false

        if let match = base.range(of: #"S(\d{1,2})E(\d{1,3})"#, options: [.regularExpression, .caseInsensitive]) {
            let text = String(base[match]).uppercased()
            let parts = text.dropFirst().split(separator: "E")
            if parts.count == 2 {
                season = Int(parts[0])
                episode = Int(parts[1])
                isEpisode = true
            }
            base = base.replacingCharacters(in: match, with: " ")
        } else if let match = base.range(of: #"第\s*(\d{1,4})\s*[集话話]"#, options: .regularExpression) {
            let text = String(base[match])
            let digits = text.filter { $0.isNumber }
            episode = Int(digits)
            isEpisode = episode != nil
            base = base.replacingCharacters(in: match, with: " ")
        }

        // 清理画质、编码、来源标签
        let noise = ["2160p", "1080p", "720p", "480p", "4k", "uh d", "uhd", "bluray", "blu-ray", "bdrip", "webrip",
                     "web-dl", "webdl", "hdr", "hdr10", "dv", "dolby vision", "atmos", "dts", "aac", "x264", "x265",
                     "h264", "h265", "hevc", "av1", "10bit", "8bit", "remux", "proper", "repack", "extended",
                     "internal", "multi", "chs", "eng", "国粤双语", "国语", "粤语", "中字", "双语"]
        var title = base
        for token in noise {
            title = title.replacingOccurrences(of: token, with: " ", options: .caseInsensitive)
        }
        title = title.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
        title = title.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " -_·"))

        if title.isEmpty { title = (filename as NSString).deletingPathExtension }
        return ParsedName(title: title, year: year, season: season, episode: episode, isEpisode: isEpisode)
    }
}
