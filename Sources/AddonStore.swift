import Foundation
import SwiftUI

struct InstalledAddon: Codable, Identifiable, Hashable {
    var id: String
    var manifestURL: String
    var baseURL: String
    var name: String
    var version: String
    var enabled: Bool
    var catalogs: [CatalogRef]
    var providesMeta: Bool
    var providesStream: Bool

    var base: URL? { URL(string: baseURL) }
}

@MainActor
final class AddonStore: ObservableObject {
    static let shared = AddonStore()

    @Published private(set) var addons: [InstalledAddon] = []
    @Published var lastError: String?

    private let storageKey = "orion.installed.addons"
    private let seededKey = "orion.seeded.defaults"

    /// 首次启动预置的公共扩展，可在设置里删掉或关掉。
    private let defaultManifests = [
        "https://v3-cinemeta.strem.io/manifest.json",
        "https://torrentio.strem.fun/manifest.json"
    ]

    private init() {
        load()
    }

    // MARK: Persistence

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([InstalledAddon].self, from: data) else { return }
        addons = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(addons) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    // MARK: Mutations

    /// 首次启动预置扩展。只有至少成功装上一个才标记完成，否则下次启动继续尝试。
    func seedDefaultsIfNeeded() async {
        // 已经装好扩展就不再折腾；扩展列表为空时每次启动都重试，避免一次网络抖动就永久空白。
        guard addons.isEmpty else {
            UserDefaults.standard.set(true, forKey: seededKey)
            return
        }

        var installed = 0
        for url in defaultManifests where !addons.contains(where: { $0.manifestURL == url }) {
            do {
                _ = try await add(manifestURL: url)
                installed += 1
            } catch {
                lastError = "预置 \(URL(string: url)?.host ?? url) 失败：\(error.localizedDescription)"
            }
        }

        if installed > 0 {
            UserDefaults.standard.set(true, forKey: seededKey)
            lastError = nil
        }
    }

    @discardableResult
    func add(manifestURL raw: String) async throws -> InstalledAddon {
        let normalized = AddonClient.normalized(raw)
        if addons.contains(where: { $0.manifestURL == normalized }) {
            throw AddonError.alreadyInstalled
        }
        // 支持 GitHub raw 链接被墙时，自动尝试镜像（仅对 raw.githubusercontent.com 生效）
        let candidates = mirrorCandidates(for: normalized)
        var lastError: Error = AddonError.invalidURL

        for candidate in candidates {
            do {
                let (manifest, base) = try await AddonClient.shared.manifest(from: candidate)
                guard let manifestID = manifest.id, !manifestID.isEmpty else {
                    throw AddonError.decoding
                }
                let addon = InstalledAddon(
                    id: manifestID,
                    manifestURL: candidate,
                    baseURL: base.absoluteString,
                    name: manifest.displayName,
                    version: manifest.version ?? "-",
                    enabled: true,
                    catalogs: manifest.catalogs ?? [],
                    providesMeta: manifest.provides("meta"),
                    providesStream: manifest.provides("stream")
                )
                addons.append(addon)
                persist()
                return addon
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// GitHub 原始域名在部分网络下不可用，这里给几个公共代理做兜底。
    private func mirrorCandidates(for url: String) -> [String] {
        guard url.contains("raw.githubusercontent.com") else { return [url] }
        var list = [url]
        let path = url.replacingOccurrences(of: "https://raw.githubusercontent.com/", with: "")
        list.append("https://gh-proxy.com/https://raw.githubusercontent.com/" + path)
        list.append("https://ghfast.top/https://raw.githubusercontent.com/" + path)
        if let range = path.range(of: "/refs/heads/") {
            let repo = String(path[..<range.lowerBound])
            let rest = String(path[range.upperBound...])
            list.append("https://cdn.jsdelivr.net/gh/\(repo)@\(rest)")
        }
        return list
    }

    func remove(_ addon: InstalledAddon) {
        addons.removeAll { $0.id == addon.id }
        persist()
    }

    func setEnabled(_ addon: InstalledAddon, enabled: Bool) {
        guard let index = addons.firstIndex(where: { $0.id == addon.id }) else { return }
        addons[index].enabled = enabled
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        addons.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    // MARK: Queries

    var enabledAddons: [InstalledAddon] { addons.filter(\.enabled) }
    var catalogs: [(addon: InstalledAddon, catalog: CatalogRef)] {
        enabledAddons.flatMap { addon in addon.catalogs.map { (addon, $0) } }
    }
    var metaAddons: [InstalledAddon] { enabledAddons.filter(\.providesMeta) }
    var streamAddons: [InstalledAddon] { enabledAddons.filter(\.providesStream) }
}
