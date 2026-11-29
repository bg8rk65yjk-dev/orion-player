import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: AddonStore
    @State private var query = ""
    @State private var results: [MetaItem] = []
    @State private var isSearching = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let message {
                        ErrorBanner(text: message).padding(.horizontal, 16)
                    }
                    if isSearching {
                        ProgressView().padding(.top, 40)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 16) {
                        ForEach(results) { meta in
                            NavigationLink(value: meta) {
                                PosterCard(meta: meta, width: 104)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 16)
            }
            .background(Color.black)
            .navigationTitle("搜索")
            .navigationDestination(for: MetaItem.self) { meta in
                DetailView(meta: meta)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "输入影片或剧集名称")
            .onSubmit(of: .search) {
                Task { await runSearch() }
            }
        }
    }

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return }
        isSearching = true
        message = nil
        defer { isSearching = false }

        var collected: [MetaItem] = []
        var seen = Set<String>()

        await withTaskGroup(of: [MetaItem].self) { group in
            for addon in store.enabledAddons {
                guard let base = addon.base else { continue }
                for catalog in addon.catalogs where catalog.supportsSearch {
                    let type = catalog.type
                    let catalogID = catalog.id
                    group.addTask {
                        (try? await AddonClient.shared.catalog(
                            base: base,
                            type: type,
                            id: catalogID,
                            search: trimmed
                        )) ?? []
                    }
                }
            }
            for await found in group {
                for meta in found where !seen.contains(meta.id) {
                    seen.insert(meta.id)
                    collected.append(meta)
                }
            }
        }

        collected.sort { ($0.imdbRating ?? "0") > ($1.imdbRating ?? "0") }
        results = collected
        if collected.isEmpty {
            message = "没有搜到结果。该扩展可能不支持搜索，或网络无法访问。"
        }
    }
}
