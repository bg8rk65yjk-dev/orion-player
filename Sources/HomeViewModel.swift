import Foundation
import Combine

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var rows: [CatalogRow] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private var loaded = false

    func loadIfNeeded(force: Bool = false) async {
        guard force || !loaded else { return }
        await reload()
    }

    func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let store = AddonStore.shared
        let catalogs = Array(store.catalogs.prefix(12))

        var results: [CatalogRow] = []
        await withTaskGroup(of: CatalogRow?.self) { group in
            for pair in catalogs {
                guard let base = pair.addon.base else { continue }
                let catalog = pair.catalog
                group.addTask {
                    do {
                        let metas = try await AddonClient.shared.catalog(
                            base: base,
                            type: catalog.type,
                            id: catalog.id
                        )
                        guard !metas.isEmpty else { return nil }
                        return CatalogRow(
                            id: "\(pair.addon.id)|\(catalog.key)",
                            addonName: pair.addon.name,
                            title: catalog.displayName,
                            type: catalog.type,
                            catalogId: catalog.id,
                            metas: metas
                        )
                    } catch {
                        return nil
                    }
                }
            }
            for await row in group {
                if let row { results.append(row) }
            }
        }

        rows = results.sorted { lhs, rhs in
            if lhs.addonName == rhs.addonName { return lhs.title < rhs.title }
            return lhs.addonName < rhs.addonName
        }
        loaded = true
        if rows.isEmpty, let last = store.lastError {
            errorMessage = "\(last)\n\n到「设置 → 网络诊断」看具体原因。"
        } else if rows.isEmpty, store.enabledAddons.isEmpty {
            errorMessage = "还没有安装任何扩展。到「设置 → 扩展」添加一个清单链接，例如 https://v3-cinemeta.strem.io/manifest.json"
        } else if rows.isEmpty {
            errorMessage = "扩展已安装，但首页没取到目录。可能是网络不通，或该扩展目录为空。"
        }
    }
}
