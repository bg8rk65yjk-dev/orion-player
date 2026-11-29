import SwiftUI

struct PlayerPayload: Identifiable {
    let id = UUID()
    let url: URL
    let headers: [String: String]
    let title: String
    let contentID: String
}

struct SourcesView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @State private var showAdd = false
    @State private var showGuangyaLogin = false
    @State private var editing: MediaSource?
    @State private var browsing: MediaSource?

    var body: some View {
        NavigationStack {
            List {
                if sourceStore.sources.isEmpty {
                    Section {
                        EmptyStateView(
                            title: "还没有接入任何源",
                            message: "可以添加 WebDAV（含光鸭云盘）或局域网里的 Emby 服务器，直接浏览并播放原盘、MKV、ISO。",
                            systemImage: "externaldrive.badge.plus"
                        )
                        .listRowBackground(Color.clear)
                        .frame(height: 260)
                    }
                }

                if !sourceStore.sources.isEmpty {
                    Section("已连接") {
                        ForEach(sourceStore.sources) { source in
                            Button {
                                browsing = source
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: source.kind.systemImage)
                                        .frame(width: 28, height: 28)
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.name).font(.headline)
                                        Text(URL(string: source.baseURL)?.host ?? source.baseURL)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(source.kind.label)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if source.kind != .guangya {
                                    Button("编辑") { editing = source }
                                }
                                Button("删除", role: .destructive) { sourceStore.remove(source) }
                            }
                        }
                    }
                }

                Section("快捷添加") {
                    Button {
                        showGuangyaLogin = true
                    } label: {
                        Label("光鸭云盘（验证码登录）", systemImage: "cloud.fill")
                    }
                    Button {
                        editing = MediaSource(kind: .webdav, name: "光鸭云盘", baseURL: "", isGuangya: true)
                    } label: {
                        Label("光鸭云盘（WebDAV 预设）", systemImage: "externaldrive.connected.to.line.below")
                    }
                    Button {
                        showAdd = true
                    } label: {
                        Label("添加 WebDAV / Emby", systemImage: "plus.circle.fill")
                    }
                }
            }
            .navigationTitle("媒体源")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showGuangyaLogin) {
                GuangyaLoginView { created in
                    sourceStore.add(created)
                }
            }
            .sheet(isPresented: $showAdd) {
                SourceEditor(source: MediaSource(kind: .webdav, name: "", baseURL: "")) { created in
                    sourceStore.add(created)
                }
            }
            .sheet(item: $editing) { source in
                SourceEditor(source: source) { updated in
                    if sourceStore.sources.contains(where: { $0.id == updated.id }) {
                        sourceStore.update(updated)
                    } else {
                        sourceStore.add(updated)
                    }
                }
            }
            .fullScreenCover(item: $browsing) { source in
                SourceBrowserView(source: source)
            }
        }
    }
}

// MARK: - 源编辑

struct SourceEditor: View {
    @Environment(\.dismiss) private var dismiss

    @State private var draft: MediaSource
    @State private var testing = false
    @State private var testMessage: String?
    @State private var tested = false
    private let onSave: (MediaSource) -> Void

    init(source: MediaSource, onSave: @escaping (MediaSource) -> Void) {
        _draft = State(initialValue: source)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("类型") {
                    Picker("类型", selection: $draft.kind) {
                        ForEach([SourceKind.webdav, .emby], id: \.self) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField("名称", text: $draft.name)
                }

                Section("服务器") {
                    TextField("地址，如 https://dav.example.com/dav", text: $draft.baseURL)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()

                    if draft.kind == .emby {
                        TextField("API Key（可只填这个）", text: $draft.apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("用户名", text: $draft.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码", text: $draft.password)
                    } else {
                        TextField("用户名", text: $draft.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码", text: $draft.password)
                    }
                }

                if draft.isGuangya {
                    Section("光鸭云盘怎么填") {
                        Text("光鸭云盘 App → 我的 → 云盘设置 → 开启 WebDAV，记下地址、账号、密码。\n地址形如 https://xxx.guangya.cn:5006/dav，直接粘贴到上面即可，账号密码用 WebDAV 那一组。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        Task { await runTest() }
                    } label: {
                        HStack {
                            if testing { ProgressView().controlSize(.small) }
                            Text(testing ? "正在连接…" : "测试连接")
                        }
                    }
                    .disabled(testing || draft.baseURL.isEmpty)

                    if let testMessage {
                        Text(testMessage)
                            .font(.footnote)
                            .foregroundStyle(tested ? .green : .orange)
                    }
                }

                Section {
                    Text(draft.kind == .webdav
                         ? "WebDAV 直接按原文件播放，ISO / MKV / 杜比视界都走 libmpv。"
                         : "Emby 用原文件直连（static=true），不转码，画质与音轨保持原样。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(draft.name.isEmpty ? "添加源" : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var value = draft
                        value.baseURL = MediaSource.normalize(value.baseURL)
                        if value.name.trimmingCharacters(in: .whitespaces).isEmpty {
                            value.name = value.isGuangya ? "光鸭云盘" : value.kind.label
                        }
                        onSave(value)
                        dismiss()
                    }
                    .disabled(draft.baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    @MainActor
    private func runTest() async {
        testing = true
        testMessage = nil
        tested = false
        var value = draft
        value.baseURL = MediaSource.normalize(value.baseURL)

        do {
            if value.kind == .webdav {
                let entries = try await WebDAVClient(source: value).list(path: "/")
                testMessage = "连接成功，根目录 \(entries.count) 项"
            } else {
                let client = EmbyClient(source: value)
                let session = try await client.ensureSession()
                _ = session
                let entries = try await client.list(parentID: nil)
                testMessage = "连接成功，媒体库 \(entries.count) 个"
            }
            tested = true
        } catch {
            testMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        testing = false
    }
}

// MARK: - 浏览

struct BrowseCrumb: Identifiable, Hashable {
    let path: String
    let title: String
    var id: String { path + title }
}

struct SourceBrowserView: View {
    let source: MediaSource

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var scrapeStore: ScrapeStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var sourceStore: SourceStore

    @State private var path: String = "/"
    @State private var history: [BrowseCrumb] = []
    @State private var entries: [RemoteEntry] = []
    @State private var loading = false
    @State private var errorText: String?
    @State private var playing: PlayerPayload?
    @State private var matching: RemoteEntry?
    @State private var webdav: WebDAVClient?
    @State private var emby: EmbyClient?
    @State private var guangya: GuangyaClient?
    @State private var scrapeStatus: String?
    @State private var scraping = false

    var body: some View {
        NavigationStack {
            Group {
                if loading && entries.isEmpty {
                    ProgressView("读取中…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorText, entries.isEmpty {
                    VStack(spacing: 14) {
                        ErrorBanner(text: errorText)
                        Button("重试") { Task { await reload() } }
                    }
                    .padding()
                } else {
                    List {
                        if !history.isEmpty {
                            Button {
                                goBack()
                            } label: {
                                Label("返回上一级", systemImage: "chevron.left")
                            }
                        }
                        ForEach(entries) { entry in
                            row(entry)
                        }
                        if entries.isEmpty {
                            Text("这个目录是空的").foregroundStyle(.secondary)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(currentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if scraping {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Task { await scrapeAll() }
                        } label: {
                            Image(systemName: "sparkles")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                VStack(spacing: 6) {
                    if let scrapeStatus {
                        Text(scrapeStatus)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                    }
                    if let errorText, !entries.isEmpty {
                        ErrorBanner(text: errorText).padding(.horizontal, 16)
                    }
                }
            }
            .fullScreenCover(item: $playing) { payload in
                PlayerScreen(source: placeholderSource(url: payload.url), title: payload.title, contentID: payload.contentID, startAt: library.progress(for: payload.contentID), httpHeaders: payload.headers)
                    .environmentObject(library)
            }
            .sheet(item: $matching) { entry in
                MatchSheet(
                    sourceID: source.id,
                    entry: entry,
                    initialKeyword: MetadataSearch.parse(filename: entry.name).title
                ) { info in
                    scrapeStore.set(info, for: source.id, path: entry.path)
                }
                .environmentObject(scrapeStore)
            }
            .task { await prepare() }
        }
    }

    private var currentTitle: String {
        history.last?.title ?? source.name
    }

    private func row(_ entry: RemoteEntry) -> some View {
        let info = scrapeStore.info(for: source.id, path: entry.path)
        return HStack(spacing: 12) {
            thumbnail(entry: entry, info: info)
            VStack(alignment: .leading, spacing: 3) {
                Text(info?.title ?? entry.name)
                    .font(.subheadline.weight(info == nil ? .regular : .semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let info, let year = info.year {
                        Text(year)
                    }
                    if entry.isDirectory {
                        Text("文件夹")
                    } else {
                        Text((entry.name as NSString).pathExtension.uppercased())
                        if let size = entry.size {
                            Text(byteString(size))
                        }
                    }
                    if info != nil {
                        Text("已匹配").foregroundStyle(.green)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if entry.isDirectory {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            } else if entry.isVideo && info == nil {
                Button {
                    matching = entry
                } label: {
                    Text("匹配")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if entry.isDirectory {
                history.append(BrowseCrumb(path: path, title: currentTitle))
                path = entry.path
                Task { await reload() }
            } else if entry.isVideo {
                Task { await play(entry, info: info) }
            }
        }
        .contextMenu {
            if entry.isVideo {
                Button("手动匹配影片") { matching = entry }
                if info != nil {
                    Button("清除匹配", role: .destructive) {
                        scrapeStore.set(nil, for: source.id, path: entry.path)
                    }
                }
            }
        }
    }

    private func thumbnail(entry: RemoteEntry, info: ScrapedInfo?) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.08))
            if entry.isDirectory {
                Image(systemName: "folder.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
            } else if let url = info?.posterURL ?? entry.imageURL {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "film").foregroundStyle(.white.opacity(0.3))
                    }
                }
            } else {
                Image(systemName: "film").foregroundStyle(.white.opacity(0.3))
            }
        }
        .frame(width: 44, height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func byteString(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        return String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }

    private func placeholderSource(url: URL) -> StreamSource {
        StreamSource(addonName: source.name, stream: StreamItem(name: nil, title: nil, description: nil, url: url.absoluteString, infoHash: nil, fileIdx: nil, behaviorHints: nil))
    }

    @MainActor
    private func play(_ entry: RemoteEntry, info: ScrapedInfo?) async {
        do {
            var url: URL
            var headers: [String: String] = [:]
            if source.kind == .webdav {
                guard let webdav else { throw RemoteError.badURL }
                url = try webdav.url(for: entry.path)
                headers = webdav.authHeaders
            } else if source.kind == .guangya {
                guard let guangya else { throw RemoteError.badURL }
                let fileID = entry.path.replacingOccurrences(of: "gy:", with: "")
                url = try await guangya.downloadURL(fileID: fileID)
            } else {
                guard let emby else { throw RemoteError.badURL }
                let result = try emby.streamURL(itemPath: entry.path)
                url = result.0
                headers = result.1
            }
            let parsed = MetadataSearch.parse(filename: entry.name)
            let title = info?.title ?? parsed.title
            playing = PlayerPayload(url: url, headers: headers, title: title, contentID: "\(source.id)|\(entry.path)")
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func goBack() {
        guard let last = history.popLast() else { return }
        path = last.path
        Task { await reload() }
    }

    @MainActor
    private func prepare() async {
        switch source.kind {
        case .webdav: webdav = WebDAVClient(source: source)
        case .emby: emby = EmbyClient(source: source)
        case .guangya:
            let client = GuangyaClient(source: source)
            client.onTokenUpdate = { access, refresh in
                Task { @MainActor in
                    var updated = source
                    updated.accessToken = access
                    updated.refreshToken = refresh
                    sourceStore.update(updated)
                }
            }
            guangya = client
        }
        await reload()
    }

    @MainActor
    private func reload() async {
        loading = true
        errorText = nil
        do {
            var list: [RemoteEntry] = []
            if source.kind == .webdav, let webdav {
                list = try await webdav.list(path: path)
            } else if source.kind == .emby, let emby {
                let parent: String? = path == "/" ? nil : path
                list = try await emby.list(parentID: parent)
            } else if source.kind == .guangya, let guangya {
                let parent = path == "/" ? "" : path.replacingOccurrences(of: "gy:", with: "")
                let raw = try await guangya.list(parentID: parent)
                list = raw.map { RemoteEntry(path: "gy:\($0.fileID)", name: $0.name, isDirectory: $0.isFolder, size: $0.size, imageURL: nil) }
            }
            entries = list
            await autoScrape(list)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }

    @MainActor
    private func scrapeAll() async {
        scraping = true
        scrapeStatus = nil
        defer { scraping = false }

        let videos = entries.filter { $0.isVideo }
        guard !videos.isEmpty else {
            scrapeStatus = "这个目录里没有可刮削的视频文件"
            return
        }

        var success = 0
        var failed: [String] = []
        for entry in videos {
            if scrapeStore.info(for: source.id, path: entry.path) != nil {
                success += 1
                continue
            }
            let parsed = MetadataSearch.parse(filename: entry.name)
            let keyword = parsed.year.map { "\(parsed.title) \($0)" } ?? parsed.title
            let results = await MetadataSearch.search(keyword)
            if results.isEmpty, parsed.year != nil {
                let retry = await MetadataSearch.search(parsed.title)
                if let first = pick(retry, parsed: parsed) {
                    save(first, for: entry)
                    success += 1
                    continue
                }
            }
            if let first = pick(results, parsed: parsed) {
                save(first, for: entry)
                success += 1
            } else {
                failed.append(entry.name)
            }
        }

        scrapeStatus = failed.isEmpty
            ? "已匹配 \(success) 部"
            : "已匹配 \(success) 部，\(failed.count) 部没搜到（可手动匹配）"
    }

    private func pick(_ results: [MetaSearchResult], parsed: MetadataSearch.ParsedName) -> MetaSearchResult? {
        if parsed.isEpisode {
            return results.first(where: { $0.type == "series" }) ?? results.first
        }
        return results.first(where: { $0.type == "movie" }) ?? results.first
    }

    private func save(_ result: MetaSearchResult, for entry: RemoteEntry) {
        let info = ScrapedInfo(metaID: result.id, title: result.title, poster: result.poster, year: result.year, overview: nil, type: result.type)
        scrapeStore.set(info, for: source.id, path: entry.path)
    }

    @MainActor
    private func autoScrape(_ list: [RemoteEntry]) async {
        let candidates = list.filter { $0.isVideo && scrapeStore.info(for: source.id, path: $0.path) == nil }.prefix(8)
        for entry in candidates {
            let parsed = MetadataSearch.parse(filename: entry.name)
            guard parsed.title.count >= 2 else { continue }
            let results = await MetadataSearch.search(parsed.title + (parsed.year.map { " \($0)" } ?? ""))
            if let best = results.first(where: { $0.type == (parsed.isEpisode ? "series" : "movie") }) ?? results.first {
                var info = ScrapedInfo(metaID: best.id, title: best.title, poster: best.poster, year: best.year, overview: nil, type: best.type)
                if let overview = await MetadataSearch.overview(type: best.type, id: best.id) {
                    info.overview = overview
                }
                scrapeStore.set(info, for: source.id, path: entry.path)
            }
        }
    }
}

// MARK: - 手动匹配

struct MatchSheet: View {
    let sourceID: String
    let entry: RemoteEntry
    let initialKeyword: String
    let onSelect: (ScrapedInfo?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var keyword: String
    @State private var results: [MetaSearchResult] = []
    @State private var searching = false
    @State private var errorText: String?

    init(sourceID: String, entry: RemoteEntry, initialKeyword: String, onSelect: @escaping (ScrapedInfo?) -> Void) {
        self.sourceID = sourceID
        self.entry = entry
        self.initialKeyword = initialKeyword
        self.onSelect = onSelect
        _keyword = State(initialValue: initialKeyword)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("影片名 / 剧名", text: $keyword)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await runSearch() } }
                        Button("搜索") { Task { await runSearch() } }
                            .disabled(searching)
                    }
                    Text(entry.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let errorText {
                        Text(errorText).font(.footnote).foregroundStyle(.orange)
                    }
                }

                Section("结果") {
                    ForEach(results) { result in
                        Button {
                            let info = ScrapedInfo(metaID: result.id, title: result.title, poster: result.poster, year: result.year, overview: nil, type: result.type)
                            onSelect(info)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: result.posterURL) { phase in
                                    if case .success(let image) = phase {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Color.white.opacity(0.08)
                                    }
                                }
                                .frame(width: 40, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title).font(.subheadline)
                                    Text("\(result.type == "series" ? "剧集" : "电影")\(result.year.map { " · \($0)" } ?? "")")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if results.isEmpty && !searching {
                        Text("搜一下片名，点结果即可绑定").font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button("清除匹配", role: .destructive) {
                        onSelect(nil)
                        dismiss()
                    }
                }
            }
            .navigationTitle("匹配影片信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if results.isEmpty { await runSearch() }
            }
        }
    }

    private func runSearch() async {
        searching = true
        errorText = nil
        let found = await MetadataSearch.search(keyword)
        if found.isEmpty { errorText = "没搜到，换个片名或只留关键字试试" }
        results = found
        searching = false
    }
}
