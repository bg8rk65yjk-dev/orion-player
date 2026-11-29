import Foundation

@MainActor
enum RemotePlayback {
    static func payload(source: MediaSource, path: String, title: String) async throws -> PlayerPayload {
        if source.kind == .webdav {
            let client = WebDAVClient(source: source)
            return PlayerPayload(
                url: try client.url(for: path),
                headers: client.authHeaders,
                title: title,
                contentID: "\(source.id)|\(path)"
            )
        }

        let client = EmbyClient(source: source)
        _ = try await client.ensureSession()
        let result = try client.streamURL(itemPath: path)
        return PlayerPayload(
            url: result.0,
            headers: result.1,
            title: title,
            contentID: "\(source.id)|\(path)"
        )
    }
}
