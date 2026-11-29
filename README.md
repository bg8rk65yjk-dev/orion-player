# Orion Player

一个 SwiftUI 写的 iOS 流媒体播放器，跑 Stremio Addon 协议，交互逻辑参考 Nuvio：扩展管理 → 目录浏览 → 详情/剧集 → 聚合播放源 → 播放。

## 怎么拿到 ipa（不需要 Mac）

1. 新建一个 GitHub 仓库（私有即可），把本目录全部文件推上去。
2. 推送到 `main` 后，Actions 会自动跑 `Build unsigned IPA`；也可以在 Actions 页面手动 `Run workflow`。
3. 约 5 分钟后，在该次运行的 Artifacts 里下载 `OrionPlayer-ipa`，解压得到 `OrionPlayer.ipa`。
4. 用你自己的签名工具（轻松签 / ESign / Sideloadly / AltStore）签名安装。

产物是**未签名**的 ipa，`CODE_SIGNING_ALLOWED=NO`，所以任何证书都能签。首次打开若提示未受信任，去「设置 → 通用 → VPN与设备管理」信任描述文件。

如果你有 Mac，也可以本地构建：

```bash
brew install xcodegen
xcodegen generate
open OrionPlayer.xcodeproj
```

选择真机 + 自己的 Team，直接 Run 即可。

## 已包含的功能

| 模块 | 状态 | 说明 |
| --- | --- | --- |
| Addon 协议客户端 | ✅ | manifest / catalog / meta / stream 四个端点，含 search 扩展参数 |
| 扩展管理 | ✅ | 粘贴链接安装、开关、删除、拖动排序、一键装推荐 |
| 首页多目录 | ✅ | 按扩展聚合多个横向栏目，并发拉取，单栏失败不影响其他栏 |
| 搜索 | ✅ | 遍历所有支持 search 的目录，结果去重按 IMDb 分排序 |
| 详情页 | ✅ | 背景图、评分、简介、季/集选择 |
| 播放源聚合 | ✅ | 并发查所有提供 stream 的扩展，按可播放性 + 体积排序 |
| 播放器 | ✅ | AVPlayerViewController，支持画中画、后台音频、断点续播 |
| 媒体库 | ✅ | 收藏、进度记录、继续观看栏目 |
| 网络兜底 | ✅ | GitHub raw 链接自动尝试 gh-proxy / ghfast / jsDelivr 镜像 |

## 当前版本的边界（重要）

- **播放内核是 AVPlayer**，只吃 HLS(.m3u8) 和 MP4。MKV、DTS 音轨、ASS 特效字幕这些 Nuvio 靠 libmpv 才有的能力，这里没有。要补齐就得引入 MobileVLCKit / mpv，包体也会从 5 MB 涨到 80 MB 以上。
- **只提供 infoHash 的源不能播**，需要 debrid 解析成直链，或内置 torrent 引擎。列表里会明确标注「需 debrid / torrent 支持」。
- **没有 JS 插件仓库（scrapers）支持**。Nuvio 那套是嵌入式 QuickJS 跑 `.js` 抓取脚本，需要额外集成 JS 引擎和原生网络桥；当前版本只走标准 HTTP 协议源。
- **没有 Trakt / 下载离线 / 桌面小组件**。这几个是独立工程，建议下一轮单独做。

## 代码结构

```
project.yml                    XcodeGen 工程定义（含 ATS、后台音频等 plist 配置）
Sources/
  OrionApp.swift               App 入口、Tab 结构、音频会话
  Models.swift                 协议数据模型
  AddonClient.swift            HTTP 客户端 + 端点拼接
  AddonStore.swift             扩展持久化与开关
  LibraryStore.swift           媒体库与进度
  HomeViewModel.swift          首页并发拉目录
  HomeView.swift               首页
  SearchView.swift             搜索
  DetailView.swift             详情 / 季集 / 源列表
  PlayerScreen.swift           AVPlayer 封装 + 进度保存
  LibraryView.swift            媒体库
  AddonSettingsView.swift      扩展管理
  Components.swift             通用组件
.github/workflows/build-ipa.yml  云端构建
```

## 下一轮可以加的

1. 引入 mpv/VLC 内核，解决 MKV 与 ASS 字幕。
2. 嵌入式 JS 引擎（QuickJS 或 JavaScriptCore）+ fetch 桥，支持 Nuvio 插件仓库。
3. debrid 集成（Real-Debrid / AllDebrid），把 infoHash 自动转直链。
4. Trakt OAuth 与跨设备进度同步。
