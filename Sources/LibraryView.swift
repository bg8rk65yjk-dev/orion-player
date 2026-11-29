import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var scrapeStore: ScrapeStore

    @State private var playing: PlayerPayload?
    @State private var loadingItemID: String?
    @State private var errorText: String?

    private var movies: [ScrapedItem] { scrapeStore.items.filter { $0.isMovie } }
    private var series: [ScrapedItem] { scrapeStore.items.filter { !$0.isMovie } }

    var body: some View {
        NavigationStack {
            Group {
                if scrapeStore.items.isEmpty && library.entries.isEmpty {
                    EmptyStateView(
                        title: "媒体库是空的",
                        message: "先到「源」里浏览网盘，点右上角 ✨ 刮削；匹配好的影片会自动分类进这里。",
                        systemImage: "square.stack"
                    )
                } else {
                    List {
                        if let errorText {
                            Section {
                                ErrorBanner(text: errorText)
                            }
                            .listRowBackground(Color.clear)
                        }

                        if !movies.isEmpty {
                            Section("电影（\(movies.count)）") {
                                grid(movies)
                            }
                        }

                        if !series.isEmpty {
                            Section("剧集（\(series.count)）") {
                                grid(series)
                            }
                        }

                        if !library.entries.isEmpty {
                            Section("观看记录") {
                                ForEach(library.entries) { entry in
                                    NavigationLink(value: entry) {
                                        HStack(spacing: 12) {
                                            posterThumb(url: entry.posterURL, width: 46, height: 66)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(entry.name).font(.subheadline.weight(.semibold))
                                                Text(entry.resumeLabel)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                ProgressView(value: entry.progressFraction).tint(.orange)
                                            }
                                        }
                                        .padding(.vertical, 2)
                                    }
                                }
                                .onDelete { indexSet in
                                    for index in indexSet {
                                        library.remove(library.entries[index])
                                    }
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color.black)
            .navigationTitle("媒体库")
            .navigationDestination(for: LibraryEntry.self) { entry in
                DetailView(meta: entry.asMetaItem)
            }
            .fullScreenCover(item: $playing) { payload in
                PlayerScreen(
                    source: StreamSource(
                        addonName: payload.title,
                        stream: StreamItem(name: nil, title: payload.title, description: nil, url: payload.url.absoluteString, infoHash: nil, fileIdx: nil, behaviorHints: nil)
                    ),
                    title: payload.title,
                    contentID: payload.contentID,
                    startAt: library.progress(for: payload.contentID),
                    httpHeaders: payload.headers,
                    danmakuKeyword: payload.title
                )
                .environmentObject(library)
            }
        }
    }

    private func grid(_ items: [ScrapedItem]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
            ForEach(items) { item in
                Button {
                    Task { await play(item) }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                            posterThumb(url: item.info.posterURL, width: nil, height: 150)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            if loadingItemID == item.id {
                                Color.black.opacity(0.4)
                                ProgressView().tint(.white)
                            }
                        }
                        .frame(height: 150)

                        Text(item.info.title)
                            .font(.caption)
                            .lineLimit(2)
                            .foregroundStyle(.white)
                        if let year = item.info.year {
                            Text(year)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("从媒体库移除", role: .destructive) {
                        scrapeStore.remove(sourceID: item.sourceID, path: item.path)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func posterThumb(url: URL?, width: CGFloat?, height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.06))
            if let url {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "film").foregroundStyle(.white.opacity(0.25))
                    }
                }
            } else {
                Image(systemName: "film").foregroundStyle(.white.opacity(0.25))
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }

    @MainActor
    private func play(_ item: ScrapedItem) async {
        guard let source = sourceStore.sources.first(where: { $0.id == item.sourceID }) else {
            errorText = "这个条目所属的源已被删除"
            return
        }
        loadingItemID = item.id
        errorText = nil
        defer { loadingItemID = nil }
        do {
            let payload = try await RemotePlayback.payload(source: source, path: item.path, title: item.info.title)
            playing = payload
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

extension LibraryEntry {
    var asMetaItem: MetaItem {
        MetaItem(
            id: id,
            type: type,
            name: name,
            poster: poster,
            background: nil,
            logo: nil,
            description: nil,
            releaseInfo: nil,
            imdbRating: nil,
            runtime: nil,
            genres: nil,
            videos: nil
        )
    }
}
