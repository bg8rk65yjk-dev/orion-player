import SwiftUI

struct DetailView: View {
    let meta: MetaItem

    @EnvironmentObject private var store: AddonStore
    @EnvironmentObject private var library: LibraryStore

    @State private var detail: MetaItem?
    @State private var selectedSeason: Int?
    @State private var selectedEpisode: VideoItem?
    @State private var sources: [StreamSource] = []
    @State private var isLoadingStreams = false
    @State private var streamError: String?
    @State private var playingSource: StreamSource?

    private var current: MetaItem { detail ?? meta }

    private var seasons: [Int] {
        guard let videos = current.videos else { return [] }
        return Array(Set(videos.compactMap(\.season))).sorted()
    }

    private var episodes: [VideoItem] {
        guard let videos = current.videos else { return [] }
        guard let season = selectedSeason else { return videos }
        return videos.filter { $0.season == season }.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }
    }

    private var isSeries: Bool { seasons.count > 1 || (current.videos?.count ?? 0) > 1 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                actions
                if isSeries { seasonPicker }
                if isSeries { episodeList } else { airingInfo }
                sourcesSection
            }
            .padding(.bottom, 32)
        }
        .background(Color.black)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadDetail() }
        .fullScreenCover(item: $playingSource) { source in
            PlayerScreen(
                source: source,
                title: playingTitle,
                contentID: current.id,
                startAt: library.progress(for: current.id),
                danmakuKeyword: current.name
            )
            .environmentObject(library)
        }
    }

    // MARK: Sections

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: current.backgroundURL ?? current.posterURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Rectangle().fill(Color.white.opacity(0.08))
                }
            }
            .frame(height: 260)
            .frame(maxWidth: .infinity)
            .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.9)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 260)

            HStack(alignment: .bottom, spacing: 12) {
                if let url = current.posterURL {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Rectangle().fill(Color.white.opacity(0.1))
                    }
                    .frame(width: 92, height: 138)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(current.name).font(.title3.bold())
                    HStack(spacing: 8) {
                        if let rating = current.imdbRating {
                            Label(rating, systemImage: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                        }
                        if let release = current.releaseInfo {
                            Text(release).font(.caption).foregroundStyle(.secondary)
                        }
                        if let runtime = current.runtime {
                            Text(runtime).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let genres = current.genres, !genres.isEmpty {
                        Text(genres.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                Task { await preparePlayback() }
            } label: {
                Label("开始播放", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)

            Button {
                library.toggleSaved(current)
            } label: {
                Image(systemName: library.isSaved(current.id) ? "bookmark.fill" : "bookmark")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
    }

    private var seasonPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("季").font(.headline).padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons, id: \.self) { season in
                        Button {
                            selectedSeason = season
                            selectedEpisode = episodes.first
                        } label: {
                            Text("第 \(season) 季")
                                .font(.footnote)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    selectedSeason == season ? Color.orange : Color.white.opacity(0.1),
                                    in: Capsule()
                                )
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var episodeList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("剧集").font(.headline).padding(.horizontal, 16).padding(.bottom, 8)
            ForEach(episodes) { episode in
                Button {
                    selectedEpisode = episode
                    Task { await loadStreams(for: episode.id) }
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                            if let url = episode.thumbnailURL {
                                AsyncImage(url: url) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    EmptyView()
                                }
                            }
                        }
                        .frame(width: 96, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(episode.episodeLabel).font(.subheadline.bold())
                            Text(episode.title ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if selectedEpisode?.id == episode.id {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 124)
            }
        }
    }

    private var airingInfo: some View {
        Group {
            if let description = current.description, !description.isEmpty {
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        }
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("播放源").font(.headline)
                if isLoadingStreams { ProgressView().controlSize(.small) }
                Spacer()
                Button("重新查找") {
                    Task { await preparePlayback() }
                }
                .font(.footnote)
            }
            .padding(.horizontal, 16)

            if let streamError {
                ErrorBanner(text: streamError).padding(.horizontal, 16)
            }

            if sources.isEmpty && !isLoadingStreams {
                Text("还没有播放源。点「开始播放」或选择剧集后再查找一次。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }

            ForEach(sources) { source in
                Button {
                    guard source.stream.playableURL != nil else { return }
                    playingSource = source
                    library.ensureEntry(for: current)
                } label: {
                    sourceRow(source)
                }
                .buttonStyle(.plain)
                .disabled(source.stream.playableURL == nil)
            }
        }
    }

    private func sourceRow(_ source: StreamSource) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: source.stream.playableURL != nil ? "play.circle.fill" : "exclamationmark.triangle")
                .foregroundStyle(source.stream.playableURL != nil ? Color.orange : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.stream.name ?? source.addonName).font(.subheadline.bold())
                if let title = source.stream.title, !title.isEmpty {
                    Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 8) {
                    Text(source.addonName).font(.caption2).foregroundStyle(.tertiary)
                    if let size = source.stream.sizeLabel {
                        Text(size).font(.caption2).foregroundStyle(.tertiary)
                    }
                    if source.stream.playableURL == nil {
                        Text("需 debrid / torrent 支持").font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
    }

    private var playingTitle: String {
        if let episode = selectedEpisode { return "\(current.name) \(episode.episodeLabel)" }
        return current.name
    }

    // MARK: Data

    private func loadDetail() async {
        selectedSeason = seasons.first

        for addon in store.metaAddons {
            guard let base = addon.base else { continue }
            if let fetched = try? await AddonClient.shared.meta(base: base, type: meta.type, id: meta.id) {
                detail = fetched
                if let videos = fetched.videos, !videos.isEmpty {
                    let firstSeason = Array(Set(videos.compactMap(\.season))).sorted().first
                    selectedSeason = firstSeason
                    if selectedEpisode == nil {
                        selectedEpisode = videos
                            .filter { $0.season == firstSeason }
                            .sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }
                            .first
                    }
                }
                break
            }
        }

        if !isSeries {
            await loadStreams(for: meta.id)
        } else if let episode = selectedEpisode {
            await loadStreams(for: episode.id)
        }
    }

    private func preparePlayback() async {
        let targetID: String
        if isSeries {
            guard let episode = selectedEpisode else {
                streamError = "请先选择一集。"
                return
            }
            targetID = episode.id
        } else {
            targetID = current.id
        }
        await loadStreams(for: targetID)
        library.ensureEntry(for: current)
    }

    private func loadStreams(for contentID: String) async {
        isLoadingStreams = true
        streamError = nil
        defer { isLoadingStreams = false }

        let addons = store.streamAddons
        guard !addons.isEmpty else {
            sources = []
            streamError = "还没有安装任何提供播放源的扩展（例如 Torrentio、Comet）。"
            return
        }

        var collected: [StreamSource] = []
        await withTaskGroup(of: [StreamSource].self) { group in
            for addon in addons {
                guard let base = addon.base else { continue }
                let addonName = addon.name
                let type = meta.type
                let id = contentID
                group.addTask {
                    let items = (try? await AddonClient.shared.streams(base: base, type: type, id: id)) ?? []
                    return items.map { StreamSource(addonName: addonName, stream: $0) }
                }
            }
            for await result in group {
                collected.append(contentsOf: result)
            }
        }

        sources = collected.sorted { lhs, rhs in
            let leftPlayable = lhs.stream.playableURL != nil
            let rightPlayable = rhs.stream.playableURL != nil
            if leftPlayable != rightPlayable { return leftPlayable }
            return (lhs.stream.behaviorHints?.videoSize ?? 0) > (rhs.stream.behaviorHints?.videoSize ?? 0)
        }

        if sources.isEmpty {
            streamError = "所有扩展都没有返回播放源。可能这部片子没有资源，或网络访问被阻断。"
        }
    }
}
