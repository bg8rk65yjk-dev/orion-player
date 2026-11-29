import Foundation
import SwiftUI
import CryptoKit
import CommonCrypto

struct DanmakuComment: Identifiable, Hashable {
    let id: String
    let time: Double
    let mode: Int
    let colorValue: Int
    let text: String

    var color: Color {
        let r = Double((colorValue >> 16) & 0xFF) / 255
        let g = Double((colorValue >> 8) & 0xFF) / 255
        let b = Double(colorValue & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}

enum DanmakuError: LocalizedError {
    case notConfigured
    case rejected(Int)
    case empty
    case network

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "还没填写弹弹play 的 AppId / AppSecret"
        case .rejected(let code): return "弹幕接口被拒绝（HTTP \(code)），请检查 AppId/AppSecret"
        case .empty: return "没找到这一集的弹幕"
        case .network: return "弹幕服务器连不上"
        }
    }
}

enum DanmakuService {
    private static let host = "https://api.dandanplay.net"

    private static func signature(path: String) -> String {
        let settings = AppSettings.shared
        let appId = settings.danmakuAppId
        let secret = settings.danmakuAppSecret
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let raw = appId + timestamp + path + secret
        let digest = SHA256.hash(data: Data(raw.utf8))
        return Data(digest).base64EncodedString()
    }

    private static func request(path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        let settings = AppSettings.shared
        guard settings.danmakuReady else { throw DanmakuError.notConfigured }

        guard var components = URLComponents(string: host + path) else { throw DanmakuError.network }
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw DanmakuError.network }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(settings.danmakuAppId, forHTTPHeaderField: "X-AppId")
        request.setValue(String(Int(Date().timeIntervalSince1970)), forHTTPHeaderField: "X-Timestamp")
        request.setValue(signature(path: path), forHTTPHeaderField: "X-Signature")
        return request
    }

    static func fetch(keyword: String, episode: Int?, isEpisode: Bool) async throws -> [DanmakuComment] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DanmakuError.empty }

        var queries = [URLQueryItem(name: "anime", value: trimmed)]
        if let episode, isEpisode {
            queries.append(URLQueryItem(name: "episode", value: String(episode)))
        }

        let searchRequest = try request(path: "/api/v2/search/episodes", query: queries)
        let (data, response) = try await URLSession.shared.data(for: searchRequest)
        guard let http = response as? HTTPURLResponse else { throw DanmakuError.network }
        guard (200...299).contains(http.statusCode) else { throw DanmakuError.rejected(http.statusCode) }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let animes = json["animes"] as? [[String: Any]] else {
            throw DanmakuError.empty
        }

        var chosen: [String: Any]?
        for anime in animes {
            guard let episodes = anime["episodes"] as? [[String: Any]] else { continue }
            if let episode, let match = episodes.first(where: { ep in
                let title = ep["episodeTitle"] as? String ?? ""
                return title.contains("\(episode)") || title.contains(String(format: "%02d", episode))
            }) {
                chosen = match
                break
            }
            if chosen == nil, let first = episodes.first {
                chosen = first
            }
        }

        guard let episodeID = chosen?["episodeId"] as? Int else { throw DanmakuError.empty }

        let commentRequest = try request(
            path: "/api/v2/comment/\(episodeID)",
            query: [URLQueryItem(name: "withRelated", value: "true"), URLQueryItem(name: "chConvert", value: "1")]
        )
        let (commentData, commentResponse) = try await URLSession.shared.data(for: commentRequest)
        guard let commentHTTP = commentResponse as? HTTPURLResponse else { throw DanmakuError.network }
        guard (200...299).contains(commentHTTP.statusCode) else { throw DanmakuError.rejected(commentHTTP.statusCode) }

        guard let commentJSON = try? JSONSerialization.jsonObject(with: commentData) as? [String: Any],
              let list = commentJSON["comments"] as? [[String: Any]] else {
            throw DanmakuError.empty
        }

        var result: [DanmakuComment] = []
        result.reserveCapacity(min(list.count, 6000))
        for item in list.prefix(6000) {
            guard let p = item["p"] as? String else { continue }
            let parts = p.split(separator: ",")
            guard parts.count >= 4,
                  let time = Double(parts[0]),
                  let mode = Int(parts[1]),
                  let color = Int(parts[2]) else { continue }
            let text = item["m"] as? String ?? ""
            guard !text.isEmpty else { continue }
            let cid = item["cid"] as? Int
            result.append(DanmakuComment(id: cid.map(String.init) ?? UUID().uuidString, time: time, mode: mode, colorValue: color, text: text))
        }
        guard !result.isEmpty else { throw DanmakuError.empty }
        return result.sorted { $0.time < $1.time }
    }
}

struct DanmakuOverlay: View {
    let comments: [DanmakuComment]
    let position: Double
    let anchorDate: Date
    let playing: Bool

    private let scrollDuration: Double = 10

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
                let now = effectivePosition
                ZStack(alignment: .topLeading) {
                    ForEach(visible(now)) { comment in
                        item(comment, now: now, size: geo.size)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .allowsHitTesting(false)
    }

    private var effectivePosition: Double {
        guard playing else { return position }
        return position + min(1.2, Date().timeIntervalSince(anchorDate))
    }

    private func visible(_ now: Double) -> [DanmakuComment] {
        let windowStart = now - scrollDuration - 0.5
        let windowEnd = now + 0.3
        return comments.filter { $0.time >= windowStart && $0.time <= windowEnd }
    }

    private func item(_ comment: DanmakuComment, now: Double, size: CGSize) -> some View {
        let textWidth = CGFloat(comment.text.count) * 15 + 24
        let height: CGFloat = 26
        let laneCount = max(1, Int((size.height * 0.65) / height))
        let lane = abs(comment.id.hashValue) % laneCount

        let fontSize: CGFloat = 16

        if comment.mode == 4 || comment.mode == 5 {
            let age = now - comment.time
            let opacity = max(0, min(1, (5 - age) / 1.5))
            let y = comment.mode == 5 ? CGFloat(lane) * height + 20 : size.height * 0.78 - CGFloat(lane) * height
            return AnyView(
                Text(comment.text)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(comment.color)
                    .shadow(color: .black.opacity(0.85), radius: 2, x: 1, y: 1)
                    .frame(width: size.width)
                    .opacity(opacity)
                    .offset(y: y)
            )
        }

        let progress = (now - comment.time) / scrollDuration
        let x = size.width - progress * (size.width + textWidth)
        return AnyView(
            Text(comment.text)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(comment.color)
                .shadow(color: .black.opacity(0.85), radius: 2, x: 1, y: 1)
                .fixedSize()
                .offset(x: x, y: CGFloat(lane) * height + 16)
        )
    }
}
