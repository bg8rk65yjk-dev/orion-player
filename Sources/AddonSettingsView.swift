import SwiftUI

struct AddonSettingsView: View {
    @EnvironmentObject private var store: AddonStore
    @EnvironmentObject private var appSettings: AppSettings

    @State private var newManifestURL = ""
    @State private var isInstalling = false
    @State private var alertMessage: String?
    @State private var diagnostics: [(String, String)] = []
    @State private var isProbing = false

    private let recommendations: [(String, String)] = [
        ("Cinemeta 目录", "https://v3-cinemeta.strem.io/manifest.json"),
        ("Torrentio 播放源", "https://torrentio.strem.fun/manifest.json"),
        ("OpenSubtitles 字幕", "https://opensubtitles-v3.strem.io/manifest.json"),
        ("AIO Metadata 元数据", "https://aiometadata.elfhosted.com/manifest.json"),
        ("Comet 播放源", "https://comet.elfhosted.com/manifest.json")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("扩展清单链接，例如 https://…/manifest.json", text: $newManifestURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        Task { await install(newManifestURL) }
                    } label: {
                        HStack {
                            if isInstalling { ProgressView().controlSize(.small) }
                            Text(isInstalling ? "正在安装…" : "安装扩展")
                        }
                    }
                    .disabled(newManifestURL.isEmpty || isInstalling)
                } header: {
                    Text("添加扩展")
                } footer: {
                    Text("支持任何兼容 Stremio 协议的 manifest.json 链接。GitHub raw 链接若失败会自动尝试公共镜像。")
                }

                Section("已安装（\(store.addons.count)）") {
                    if store.addons.isEmpty {
                        Text("还没有安装任何扩展。").foregroundStyle(.secondary)
                    }
                    ForEach(store.addons) { addon in
                        AddonRow(addon: addon)
                    }
                    .onDelete { indexSet in
                        for index in indexSet { store.remove(store.addons[index]) }
                    }
                    .onMove { source, destination in
                        store.move(from: source, to: destination)
                    }
                }

                Section {
                    Button {
                        Task { await runDiagnostics() }
                    } label: {
                        HStack {
                            if isProbing { ProgressView().controlSize(.small) }
                            Text(isProbing ? "诊断中…" : "运行网络诊断")
                        }
                    }
                    .disabled(isProbing)
                    ForEach(Array(diagnostics.enumerated()), id: \.offset) { pair in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pair.element.0).font(.footnote)
                            Text(pair.element.1)
                                .font(.caption2)
                                .foregroundStyle(pair.element.1.contains("HTTP 200") ? .green : .orange)
                        }
                    }
                } header: {
                    Text("网络诊断")
                } footer: {
                    Text("逐个测试关键域名的可达性与耗时。如果这里全部失败，说明是网络层问题，换插件没用。")
                }

                Section {
                    Toggle("播放时加载弹幕", isOn: $appSettings.danmakuEnabled)
                    TextField("弹弹play AppId", text: $appSettings.danmakuAppId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("弹弹play AppSecret", text: $appSettings.danmakuAppSecret)
                } header: {
                    Text("弹幕")
                } footer: {
                    Text("弹弹play 的开放接口现在要求签名，必须填自己的 AppId/AppSecret（在 dandanplay.com 申请开放平台应用后拿到）。填好后播放会自动按片名检索弹幕；不填则只关闭弹幕，不影响播放。")
                }

                Section("一键安装推荐") {
                    ForEach(recommendations, id: \.1) { item in
                        Button(item.0) {
                            Task { await install(item.1) }
                        }
                    }
                }

                Section("关于") {
                    LabeledContent("版本", value: "1.5.1")
                    LabeledContent("协议", value: "Stremio Addon")
                    Text("播放内核为 libmpv（含 libbluray / libdovi / libplacebo / MoltenVK），支持 MKV、ISO 原盘、杜比视界、AV1 与 ASS 特效字幕。只提供 infoHash 的源仍需要 debrid 才能播放，列表里会标注。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private func runDiagnostics() async {
        isProbing = true
        diagnostics = []
        defer { isProbing = false }

        let targets: [(String, String)] = [
            ("Cinemeta 目录", "https://v3-cinemeta.strem.io/manifest.json"),
            ("Torrentio 源", "https://torrentio.strem.fun/manifest.json"),
            ("AIO Metadata", "https://aiometadata.elfhosted.com/manifest.json"),
            ("GitHub raw（应失败）", "https://raw.githubusercontent.com/yoruix/nuvio-providers/refs/heads/main/manifest.json"),
            ("gh-proxy 代理", "https://gh-proxy.com/https://raw.githubusercontent.com/yoruix/nuvio-providers/refs/heads/main/manifest.json")
        ]

        for target in targets {
            let result = await AddonClient.shared.probe(target.1)
            diagnostics.append((target.0, result))
        }
    }

    private func install(_ url: String) async {
        isInstalling = true
        defer { isInstalling = false }
        do {
            let addon = try await store.add(manifestURL: url)
            newManifestURL = ""
            alertMessage = "已安装 \(addon.name)，回到首页下拉刷新即可看到目录。"
        } catch {
            alertMessage = "安装失败：\(error.localizedDescription)"
        }
    }
}

private struct AddonRow: View {
    let addon: InstalledAddon
    @EnvironmentObject private var store: AddonStore
    @EnvironmentObject private var appSettings: AppSettings

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(addon.name).font(.headline)
                Text("v\(addon.version) · \(tags)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { addon.enabled },
                set: { store.setEnabled(addon, enabled: $0) }
            ))
            .labelsHidden()
        }
    }

    private var tags: String {
        var list: [String] = []
        if !addon.catalogs.isEmpty { list.append("目录") }
        if addon.providesMeta { list.append("元数据") }
        if addon.providesStream { list.append("播放源") }
        return list.isEmpty ? "无可用资源" : list.joined(separator: " / ")
    }
}
