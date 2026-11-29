import Foundation
import UIKit

struct RemoteEntry: Identifiable, Hashable {
    let path: String
    let name: String
    let isDirectory: Bool
    let size: Int64?
    let imageURL: URL?

    var id: String { path }

    static let videoExtensions: Set<String> = [
        "mkv", "mp4", "m4v", "mov", "ts", "m2ts", "flv", "avi", "wmv", "webm",
        "rmvb", "rm", "iso", "mpg", "mpeg", "vob", "m3u8", "tp", "f4v", "ogv"
    ]

    var isVideo: Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return RemoteEntry.videoExtensions.contains(ext)
    }
}

enum RemoteError: LocalizedError {
    case badURL
    case unauthorized
    case http(Int)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址不合法"
        case .unauthorized: return "账号或密码错误（401）"
        case .http(let code): return "服务器返回 HTTP \(code)"
        case .parse(let message): return message
        }
    }
}

private func encodePath(_ path: String) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "#?%")
    return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
}

// MARK: - WebDAV

final class WebDAVClient {
    let source: MediaSource

    init(source: MediaSource) { self.source = source }

    var authHeaders: [String: String] {
        guard !source.username.isEmpty else { return [:] }
        let token = Data("\(source.username):\(source.password)".utf8).base64EncodedString()
        return ["Authorization": "Basic \(token)"]
    }

    func url(for path: String) throws -> URL {
        guard var components = URLComponents(string: source.baseURL) else { throw RemoteError.badURL }
        let base = components.percentEncodedPath
        let joined = (base.hasSuffix("/") ? base : base + "/") + (path.hasPrefix("/") ? String(path.dropFirst()) : path)
        components.percentEncodedPath = encodePath(joined)
        guard let url = components.url else { throw RemoteError.badURL }
        return url
    }

    func list(path: String) async throws -> [RemoteEntry] {
        var request = URLRequest(url: try url(for: path))
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        for (key, value) in authHeaders { request.setValue(value, forHTTPHeaderField: key) }
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RemoteError.parse("无响应") }
        if http.statusCode == 401 { throw RemoteError.unauthorized }
        guard (200...299).contains(http.statusCode) || http.statusCode == 207 else {
            throw RemoteError.http(http.statusCode)
        }

        let raws = WebDAVListParser().parse(data: data)
        let base = URLComponents(string: source.baseURL)?.percentEncodedPath.removingPercentEncoding ?? ""
        let normalizedBase = base.hasSuffix("/") ? String(base.dropLast()) : base

        var result: [RemoteEntry] = []
        for raw in raws {
            let relative: String
            if !normalizedBase.isEmpty, raw.path.hasPrefix(normalizedBase) {
                relative = String(raw.path.dropFirst(normalizedBase.count))
            } else {
                relative = "/" + raw.name
            }
            let trimmed = relative.count > 1 && relative.hasSuffix("/") ? String(relative.dropLast()) : relative
            result.append(RemoteEntry(path: trimmed.isEmpty ? "/" : trimmed, name: raw.name, isDirectory: raw.isDirectory, size: raw.size, imageURL: nil))
        }

        let parentTrim = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return result
            .filter { $0.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) != parentTrim }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }
}

final class WebDAVListParser: NSObject, XMLParserDelegate {
    struct RawEntry {
        let path: String
        let name: String
        let isDirectory: Bool
        let size: Int64?
    }

    private var raws: [RawEntry] = []
    private var currentHref: String?
    private var currentIsCollection = false
    private var currentLength: Int64?
    private var currentText = ""

    func parse(data: Data) -> [RawEntry] {
        raws = []
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return raws
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.contains(":") ? String(elementName.split(separator: ":").last!) : elementName
        currentText = ""
        switch name {
        case "response":
            currentHref = nil
            currentIsCollection = false
            currentLength = nil
        case "collection":
            currentIsCollection = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.contains(":") ? String(elementName.split(separator: ":").last!) : elementName
        switch name {
        case "href":
            currentHref = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        case "getcontentlength":
            currentLength = Int64(currentText.trimmingCharacters(in: .whitespacesAndNewlines))
        case "response":
            if let href = currentHref, let components = URLComponents(string: href) {
                let decoded = (components.percentEncodedPath.removingPercentEncoding ?? components.percentEncodedPath)
                var path = decoded
                if path.count > 1, path.hasSuffix("/") { path.removeLast() }
                let name = (path as NSString).lastPathComponent
                if !name.isEmpty {
                    raws.append(RawEntry(path: path, name: name.removingPercentEncoding ?? name, isDirectory: currentIsCollection, size: currentLength))
                }
            }
        default:
            break
        }
        currentText = ""
    }
}

// MARK: - Emby

final class EmbyClient {
    let source: MediaSource

    init(source: MediaSource) { self.source = source }

    private var cachedToken: String?
    private var cachedUserID: String?

    private var deviceID: String {
        "orion-\(UIDevice.current.identifierForVendor?.uuidString ?? "ios")"
    }

    private func authHeader(token: String) -> String {
        "MediaBrowser Client=\"Orion\", Device=\"iPhone\", DeviceId=\"\(deviceID)\", Version=\"1.2.0\", Token=\"\(token)\""
    }

    private func request(path: String, query: [URLQueryItem] = [], token: String?) throws -> URLRequest {
        guard var components = URLComponents(string: source.baseURL) else { throw RemoteError.badURL }
        let basePath = components.percentEncodedPath
        components.percentEncodedPath = encodePath((basePath.hasSuffix("/") ? basePath : basePath + "/") + path)
        var items = query
        if let token, !token.isEmpty { items.append(URLQueryItem(name: "api_key", value: token)) }
        components.queryItems = items.isEmpty ? nil : items
        guard let url = components.url else { throw RemoteError.badURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        if let token, !token.isEmpty {
            request.setValue(authHeader(token: token), forHTTPHeaderField: "X-Emby-Authorization")
        } else {
            request.setValue("MediaBrowser Client=\"Orion\", Device=\"iPhone\", DeviceId=\"\(deviceID)\", Version=\"1.2.0\"", forHTTPHeaderField: "X-Emby-Authorization")
        }
        return request
    }

    private struct AuthResponse: Decodable {
        struct User: Decodable { let Id: String }
        let AccessToken: String?
        let User: User?
    }

    private struct EmbyItemsResponse: Decodable {
        struct Item: Decodable {
            let Id: String
            let Name: String?
            let IsFolder: Bool?
            let Overview: String?
            let ProductionYear: Int?
            let ImageTags: [String: String]?
            let SeriesName: String?
            let IndexNumber: Int?
            let ParentIndexNumber: Int?
        }
        let Items: [Item]?
    }

    func ensureSession() async throws -> (token: String, userID: String) {
        if let cachedToken, let cachedUserID, !cachedToken.isEmpty, !cachedUserID.isEmpty {
            return (cachedToken, cachedUserID)
        }

        // 1. 有 API Key 直接用它
        if !source.apiKey.isEmpty {
            var request = try request(path: "Users", token: nil)
            request.setValue(source.apiKey, forHTTPHeaderField: "X-Emby-Token")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw RemoteError.parse("无响应") }
            if http.statusCode == 401 { throw RemoteError.unauthorized }
            guard (200...299).contains(http.statusCode) else { throw RemoteError.http(http.statusCode) }

            struct UserList: Decodable { let Id: String }
            if let users = try? JSONDecoder().decode([UserList].self, from: data), let first = users.first {
                cachedToken = source.apiKey
                cachedUserID = first.Id
                return (source.apiKey, first.Id)
            }
            throw RemoteError.parse("Emby API Key 无效，或服务器未返回用户")
        }

        // 2. 用户名密码登录
        var request = try request(path: "Users/AuthenticateByName", token: nil)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: String] = ["Username": source.username, "Pw": source.password]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RemoteError.parse("无响应") }
        if http.statusCode == 401 { throw RemoteError.unauthorized }
        guard (200...299).contains(http.statusCode) else { throw RemoteError.http(http.statusCode) }

        guard let decoded = try? JSONDecoder().decode(AuthResponse.self, from: data),
              let token = decoded.AccessToken, let userID = decoded.User?.Id else {
            throw RemoteError.parse("Emby 登录失败：返回内容无法解析")
        }
        cachedToken = token
        cachedUserID = userID
        return (token, userID)
    }

    func list(parentID: String?) async throws -> [RemoteEntry] {
        let session = try await ensureSession()
        let folder = parentID ?? "root"

        if parentID == nil {
            var request = try request(path: "Users/\(session.userID)/Views", token: session.token)
            request.httpMethod = "GET"
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw RemoteError.parse("无响应") }
            if http.statusCode == 401 { throw RemoteError.unauthorized }
            guard (200...299).contains(http.statusCode) else { throw RemoteError.http(http.statusCode) }
            let decoded = try JSONDecoder().decode(EmbyItemsResponse.self, from: data)
            return try map(decoded.Items ?? [], parent: folder, token: session.token, folderOnly: true)
        }

        var query: [URLQueryItem] = [
            URLQueryItem(name: "ParentId", value: parentID),
            URLQueryItem(name: "Recursive", value: "false"),
            URLQueryItem(name: "IncludeItemTypes", value: "Folder,Movie,Series,Episode,Video,BoxSet"),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "Fields", value: "Overview,ProductionYear,ImageTags,SeriesName,IndexNumber,ParentIndexNumber"),
            URLQueryItem(name: "ImageTypeLimit", value: "1"),
            URLQueryItem(name: "EnableImageTypes", value: "Primary")
        ]
        query.removeAll { $0.value == nil }
        var request = try request(path: "Users/\(session.userID)/Items", query: query, token: session.token)
        request.httpMethod = "GET"
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RemoteError.parse("无响应") }
        if http.statusCode == 401 { throw RemoteError.unauthorized }
        guard (200...299).contains(http.statusCode) else { throw RemoteError.http(http.statusCode) }
        let decoded = try JSONDecoder().decode(EmbyItemsResponse.self, from: data)
        return try map(decoded.Items ?? [], parent: folder, token: session.token, folderOnly: false)
    }

    private func map(_ items: [EmbyItemsResponse.Item], parent: String, token: String, folderOnly: Bool) throws -> [RemoteEntry] {
        try items.compactMap { item in
            let isFolder = item.IsFolder ?? false
            if folderOnly && !isFolder { return nil }

            var imageURL: URL?
            if let tag = item.ImageTags?["Primary"], var components = URLComponents(string: source.baseURL) {
                let basePath = components.percentEncodedPath
                components.percentEncodedPath = encodePath((basePath.hasSuffix("/") ? basePath : basePath + "/") + "Items/\(item.Id)/Images/Primary")
                components.queryItems = [
                    URLQueryItem(name: "maxHeight", value: "360"),
                    URLQueryItem(name: "tag", value: tag),
                    URLQueryItem(name: "api_key", value: token)
                ]
                imageURL = components.url
            }

            var display = item.Name ?? "未命名"
            if let series = item.SeriesName, let index = item.IndexNumber {
                display = "\(series) - \(index). \(item.Name ?? "")"
            }

            return RemoteEntry(
                path: "embyitem:\(item.Id)|\(parent)",
                name: display,
                isDirectory: isFolder,
                size: nil,
                imageURL: imageURL
            )
        }
    }

    func itemID(from path: String) -> String {
        path.split(separator: "|").first.map(String.init)?.replacingOccurrences(of: "embyitem:", with: "") ?? path
    }

    func streamURL(itemPath: String) throws -> (URL, [String: String]) {
        let token = cachedToken ?? source.apiKey
        guard var components = URLComponents(string: source.baseURL) else { throw RemoteError.badURL }
        let basePath = components.percentEncodedPath
        components.percentEncodedPath = encodePath((basePath.hasSuffix("/") ? basePath : basePath + "/") + "Videos/\(itemID(from: itemPath))/stream")
        components.queryItems = [
            URLQueryItem(name: "static", value: "true"),
            URLQueryItem(name: "api_key", value: token)
        ]
        guard let url = components.url else { throw RemoteError.badURL }
        return (url, token.isEmpty ? [:] : ["X-Emby-Token": token])
    }
}
