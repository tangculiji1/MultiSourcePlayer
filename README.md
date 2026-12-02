# MultiSourcePlayer

> 免费开源 iOS 多源短剧 / 视频 / 漫画 / 小说 / 直播聚合播放器框架
> Free & open-source iOS multi-source short-drama / video / manga / novel / live aggregator player framework
>
> SwiftUI · iOS 17+ · Swift 5.9+ · Xcode 15+ · **GPL-3.0**

## 重要声明 / Important notice

**本应用不自带任何真实内容源，也不带任何视频。** 应用内置的唯一内容是公有领域小说书库（`MultiSourcePlayer/Models/PublicDomainLibrary.swift`）：4 部 Project Gutenberg 公有领域小说，全部链接在 2026-12-01 用 `curl -I` 验证过返回 200。另有一个内置示例插件 `Plugins/Examples/sample-public-domain.js`，只返回两章占位漫画页（picsum.photos），不含任何视频。演示视频已于 2026-12-02 全部移除。不含任何盗版资源、不含任何第三方正版/盗版站点的抓取器、不含真实内容站 URL。

**This app ships with NO real content sources and NO bundled video.** The only bundled content is a public-domain bookshelf (4 Project Gutenberg novels, all links verified HTTP 200 on 2026-12-01) plus a sample plugin returning placeholder manga pages only. Demo videos were removed on 2026-12-02. No pirated sources, no scrapers for copyrighted sites, no real third-party source URLs are included.

插件作者必须遵守版权法和各网站的使用条款：不要写抓取受版权保护的短剧、视频或漫画的插件，也不要分发这类插件。

Plugin authors must respect copyright and each site's terms of use. Do not write or distribute plugins that scrape copyrighted short dramas, videos, or manga from sites that forbid it.

## 功能 / Features

| Tab | 内容 |
| --- | --- |
| 首页 | 插件精选全屏 Hero（自动轮播）、继续观看横滑、插件海报墙；没有内容时显示引导空状态（去添加插件或视频源）；骨架加载 |
| 短剧 | 竖屏上下滑动信息流（`TabView` 分页），KSPlayer 播放（下一集引擎预加载），点赞/关注、选集列表；双击快进/快退、长按 2 倍速、点按显隐 UI、上下滑动调亮度/音量、捏合切换适应/填充、播完自动下一集 |
| 视频 | TVBox 最新横滑（用户导入的站点）+ 插件视频海报墙 + 分类 + 排序 + 详情（全幅剧照、海报与元信息、一键播放、剧集网格，首集播放地址预取）+ KSPlayer（播放/暂停、±10 秒、进度条、断点续播、倍速、画幅、画中画、音轨/字幕切换、睡眠定时、缓冲提示、卡顿时切换源）；详情页支持加入片单、本地评分、下载离线、分享 |
| 漫画 | 书库海报墙 + 章节列表 + 竖向滚动阅读器，页面缓存 + 预取 + 阅读进度保存；演示漫画说明卡片 |
| 我的 | 头部版本卡、继续观看、收藏/历史/片单/下载玻璃宫格，以及小说、直播、搜索、插件管理、源管理、设置的入口 |
| 小说 | 公有领域在线书库（下载后离线读）+ 本地 TXT/EPUB 导入、章节切分、分页/滚动两种阅读模式、字号/主题、TTS 朗读、离线缓存；Legado 兼容书源规则模型（不内置任何书源） |
| 直播 | M3U 频道导入、分组/收藏、EPG 节目单（XMLTV）、复用视频播放器 |
| 搜索 | 跨所有已启用插件和 TVBox 站点聚合搜索，拼音/首字母/模糊匹配，各源进度可见、可取消、可达结果优先，单个源失败互不影响 |

> 注意：iOS 的 Tab 栏最多显示 5 个，所以底部 Tab 固定为首页、短剧、视频、漫画、我的；小说、直播、搜索收在「我的」里（首页右上角的放大镜也能直接进搜索），不会被系统折进「更多」。

### 界面 / Interface

界面按开源项目「映匣（Yingxia）」的视觉与版式重做（仅参考设计语言，代码为本仓库自己实现）：

- **画布**：深海军蓝底 + 左上角靛蓝辉光；浅色模式自动换成冷白纸感底色。
- **玻璃面板**：`ultraThinMaterial` + 0.6pt 发丝描边 + 连续圆角，卡片/面板/横滑卡统一。
- **栅格**：16pt 外边距、自适应最小 104pt 海报宽（手机三列）、横间距 10、行间距 18、分区间距 28。
- **海报卡**：2:3 画幅、12pt 圆角，标题与年份/集数等小字放在图下（不压在图上），选中态用中性灰而不是彩色。
- **Hero**：满幅剧照延伸到状态栏下方，标题居中、类型/年份/评分一行、两行简介、白底「播放」胶囊 + 玻璃「详情」。
- **按压反馈**：卡片轻微缩小回弹（`LiftButtonStyle`），不做高亮闪烁。
- **设置/我的**：分组玻璃面板 + 行内控件，替代系统的 `List` 分组样式。


### 公有领域书库 / Public-domain bookshelf

内置书库（`MultiSourcePlayer/Models/PublicDomainLibrary.swift`）只有 4 部公有领域小说，全部来自 Project Gutenberg（经 GITenberg 镜像，见下）。应用不带任何视频：原来内置的 9 部公有领域电影（Blender 开源电影 + Internet Archive 老电影）和示例插件里的演示视频已于 2026-12-02 全部移除；首次启动时首页、视频、短剧 Tab 都是空状态，会引导用户去添加插件或视频源。每个小说链接在写入代码前都用 `curl -I` 验证过返回 200。

- **小说（4 部，Project Gutenberg 纯文本）**：Pride and Prejudice（1342）、The Adventures of Sherlock Holmes（1661）、Moby-Dick（2701）、Alice's Adventures in Wonderland（11）。
- **如实说明的替换**：小说正文走 GITenberg 镜像（raw.githubusercontent.com/GITenberg/…）而非 gutenberg.org 直链——因为 2026-12-01 当天 gutenberg.org 在维护（503），而 Internet Archive 的 Pride and Prejudice 与 Moby-Dick 的 `_djvu.txt` 返回 401。小说的 Gutenberg 官方编号保留在代码里，可随时换回 `https://www.gutenberg.org/ebooks/<编号>`。

插件系统：从本地 `.js` 文件或 `https` URL 安装插件，可启用/禁用/删除；每个插件在独立的沙箱 JS 运行时中运行（见下）。插件清单 v2（idj1 兼容）增加了 `pluginType`（video / shortdrama / comic / live / novel）、`allowedDomains`（声明的域名白名单，内网/IP 直连一律拒绝）、`sha256`（安装时校验）和可选的 `ed25519Signature`（作者签名，未提供公钥时只标记未验证，不伪造验证）。

### 导入插件 / 订阅 / 直播源

- **单个插件**：最顺的是「我的 → 插件管理 → 添加 → 从剪贴板粘贴」——复制一个 `.js` 插件链接后点它，应用会自动识别并安装，安装前先做 HEAD 连通性检查，装过同 id 的插件会报「已更新」而不是重复装。也可以「从文件安装」（可多选，每个 `.js` 文件的同名 `.json` 清单要放在旁边）或「从 URL 安装」。
- **i短剧插件订阅**：插件管理 →「订阅导入 → i短剧插件订阅」，填 `…/subscription.json` 订阅地址（或粘贴整份订阅 JSON）。每条 `plugins[]` 会按其 `manifest` 相对路径下载 `.idjplugin`（JSON 包：`{manifest, files}`），取出 `files[entry]` 源码安装为插件，清单里的 `engine` 记为 `iduanju`，`type` 决定它进哪个 Tab（shortdrama → 短剧）。插件跑在独立的 **i短剧兼容运行时**（JavaScriptCore）：`host.http.request / storage / crypto(md5, sha256, aes) / codec / log / error`，并有 `export default { home, category, search, detail, play }` 到本应用 `categories / list / search / detail / episodes / playUrl` 的适配。没有 `require`、没有文件系统、没有直接 `fetch`。**推荐订阅**：插件管理里的「推荐订阅」卡片建议了社区 i短剧插件订阅（`https://my-name-is-alan.github.io/idj-plugins/subscription.json`，65 个插件）。订阅只保存这个地址；点开挑选器后列表每次重新拉取（跟着发布者更新），用户自己挑要装的插件逐个安装，不会一次装上全部，插件代码不进仓库。
- **订阅导入（本应用格式）**：同一入口里的「粘贴订阅 JSON」，粘贴 `{"plugins": [清单, …]}`——只校验清单格式并列出，不会自动下载源码。
- **M3U 直播**：插件管理的「导入 M3U」或直播 Tab 里的导入按钮，选 `.m3u` 文件；复制了 M3U 链接或整份 M3U 文本后，用「从剪贴板粘贴」也会自动识别并导入。频道会存到本地，在「直播」Tab 查看。
- **TVBox / MAC 源**：「我的 → 源管理」里最顺的是「从剪贴板粘贴（自动识别）」——复制一份 TVBox 配置或订阅链接后点它，自动识别并导入。也可以粘贴整份 TVBox 配置 JSON、粘贴分享文本（含 base64 长串）、填订阅链接直接拉取（支持一次粘贴多行链接批量导入）、从 `.json` / `.txt` 文件导入（可多选）。配置里每个 `type` 为 `0` / `1` 的站点会各自成为一条源（一次通常导入十几到几十个），只保留 `api` 为 http(s) 的影视站点，重复接口自动跳过；只含 `{"urls":[…]}` 的简表和单个 CMS 接口地址也能直接吃。每条源可单独启用/禁用、测速、左滑删除。导入后：视频页出现「TVBox 最新」横滑，全局搜索会并发查询所有已启用的站点，详情页按 MacCMS 的 `vod_play_url` 拆出线路与选集，能直接播放的 http(s) 直链进选集网格。需要站点解析器的线路、magnet/ed2k 线路会被跳过。**推荐源**：源管理里的「推荐源」卡片建议了映匣视频源（`https://bright-harbor.pages.dev/v1/tvbox.json`），一键导入它的 4 个 type-3 JS 站点（Bilibili、Hongguo、Xifan、Hema）。**缺口（诚实说明）**：这 4 个站点的 `api` 是远端 `.js` 文件，要跑起来需要 TVBox JS 爬虫运行时（`req`/`fetch` 全局、规则解析、登录流程等，单个站点 JS 就 100KB+），本应用没有这个运行时，所以导入后它们只列在源管理里、标着「JS 源 · 暂不支持播放」，搜索/最新/详情都不会去调它们；配置里的 4 个直播源（自定义协议）和音乐源同样不支持。只存了站点名和 JS 地址，远端 JS 文件不会被下载或捆绑。仓库不内置任何源列表（除这两条推荐地址外）。

### 搜索、源管理与断点续播（映匣思路）

- 搜索支持中文近似标题、拼音全拼和首字母；搜索时会显示每个源的进度（搜索中/完成 N 条/失败），可随时取消；结果按可达性优先排序（先对封面做 HEAD 检查），再按评分。
- 源管理里可以启用/禁用每个插件源和 TVBox 站点、测速、更新；TVBox 站点以 MacCMS 协议直连搜索与详情，不经过任何中转。
- 收藏/历史会记住看到第几集和断点；「清除观看历史」会清掉历史和断点，但收藏不受影响。
- 播放卡住时（KSPlayer 播放失败/停滞）会提示切换源：列出其他已启用源的同一标题，选一个就从当前位置继续播。

### 播放设置

- 倍速记忆、画幅记忆（适应/填充）、自动播放下一集、睡眠定时（关/15/30/60 分钟）、画中画、音轨/字幕切换。
- 弹幕：只有样式设置（字号/不透明度/位置），没有弹幕源，不渲染真实弹幕。
- 画质：锐化关/轻度/增强，默认关闭；用 Core Image `sharpenLuminance` 近似实现，最高 1080p，渲染压力大时自动降级。
- HLS 广告跳过：默认关闭，只跳过 HLS 清单中明确标记为广告的片段，不做启发式广告检测。

## 功能来源对照 / Feature matrix

本应用的功能思路来自两个 GPL 开源项目（见 `THIRD_PARTY_NOTICES.md`），但全部代码都是本仓库自己重写的，没有直接复制上游源码，也没有打包上游的源列表或订阅地址。

| 功能 | 思路来源 | 本仓库实现 |
| --- | --- | --- |
| 插件清单 v2：类型/域名白名单/SHA-256/Ed25519 | iDuanJu idj1 | `PluginManifest` v2、`DomainAllowlist`、`PluginSubscription.swift` |
| 订阅导入、粘贴导入、M3U 导入 | iDuanJu | `PluginSubscription.swift`、`M3UParser.swift` |
| i短剧 `.idjplugin` 订阅与运行时（host.http / crypto / storage / export default 适配） | iDuanJu 插件格式 | `Plugins/IDuanJuSubscription.swift`、`Plugins/IDuanJuRuntime.swift` |
| TVBox 配置（CMS/T4/JS/Python）、测速 | iDuanJu | `TVBox/TVBoxConfig.swift`、`TVBox/TVBoxManager.swift` |
| 小说：TXT/EPUB、Legado 书源规则、分页/滚动、TTS | iDuanJu | `Novel/BookModels.swift`、`NovelLibraryView.swift`、`NovelReaderView.swift` |
| 漫画竖读/横翻、连续加载、进度 | iDuanJu | `MangaLibraryView.swift`（已有，按同一模式扩展） |
| 播放手势：双击/长按/滑动亮度音量/捏合 | iDuanJu | `Playback/PlayerGestures.swift` |
| PiP、自动下一集、倍速/画幅记忆、睡眠定时、弹幕样式、音轨字幕 | iDuanJu | `Playback/PlaybackSettings.swift`、`VideoPlayerView.swift` |
| GPU 锐化 | iDuanJu（MPVKit 思路） | `VideoUpscale`（Core Image 近似，见下） |
| 拼音/首字母/模糊搜索、各源进度、可取消、可达优先 | 映匣 | `Services/PinyinSearch.swift`、`SearchService.swift` |
| 源启用/禁用、测速、更新、自定义 CMS | 映匣 | `Services/SourceManager.swift`、`Views/SourcesView.swift` |
| 断点续播、清历史不清收藏、卡顿换源 | 映匣 | `MediaStore.swift`、`Playback/SourceSwitchSheet.swift` |
| HLS 清单标记广告跳过（可关） | 映匣 | `AdSkip`（`PlaybackSettings.swift`） |
| 锐化 关/轻度/增强、默认关、最高 1080p、自动降级 | 映匣 FSR1 思路 | `UpscaleLevel` + `VideoUpscale`（Core Image） |
| SwiftUI + QuickJS + 弹幕/离线字幕思路 | 映匣 iOS（仅思路，未复制代码） | 见 `THIRD_PARTY_NOTICES.md` |

### 明确不在范围内的 / Out of scope

- **MPVKit / libmpv**：不集成。播放内核是自带的 KSPlayer（`Vendor/KSPlayer/`）+ FFmpegKit（SPM，FFmpeg 9），走 FFmpeg + VideoToolbox + Metal 渲染，KSAVPlayer 只作回退；锐化用 Core Image 近似，不是 FSR 超分。
- **JAR 执行、Python / Node 运行时**：TVBox 配置里 Python 类型只做建模，不执行；不跑 JAR、不内嵌 Python/Node。
- **真实内容源**：不内置任何 CMS 源列表（映匣的 47 个源一个也没带）、不带任何抓取器、不带任何演示视频。例外只有两条用户明确要求内置的推荐地址（只存 URL，每次现取，不捆绑代码）：i短剧插件订阅 `https://my-name-is-alan.github.io/idj-plugins/subscription.json` 和映匣视频源 `https://bright-harbor.pages.dev/v1/tvbox.json`；其中映匣的 4 个 type-3 JS 站点因缺少 JS 爬虫运行时暂不能播放（见上）。
- **弹幕渲染**：只有样式设置，没有弹幕源。
- **EPG**：节目单需用户自己提供 XMLTV 数据（`EPGStore.parseXMLTV` 已备好），否则显示「暂无节目单」。

## 架构 / Architecture

```
┌─────────────────────────────────────────────────────────┐
│ SwiftUI Views (7 tabs)                                   │
│  ContentView (首页/短剧/视频/漫画/小说/直播/搜索/我的)      │
│  ├─ ShortDramaFeedView ── VideoPlayer (AVKit + 手势)      │
│  ├─ VideoBrowserView ── VideoDetailView ── VideoPlayerView│
│  ├─ MangaLibraryView ── MangaDetailView ── MangaReaderView│
│  ├─ NovelLibraryView ── NovelReaderView (分页/滚动/TTS)   │
│  ├─ LiveView ── LiveDetailView ── VideoPlayerView         │
│  ├─ SearchView (各源进度/取消/可达优先) · SourcesView      │
│  └─ PluginManagerView · SettingsView (播放/弹幕/画质设置) │
├─────────────────────────────────────────────────────────┤
│ Playback                                                 │
│  PlaybackSettings (倍速/画幅/睡眠/弹幕/锐化/广告跳过)      │
│  PlayerGestures (双击/长按/亮度音量/捏合) · SourceSwitchSheet│
├─────────────────────────────────────────────────────────┤
│ Services                                                 │
│  PluginManager ── SearchService / ListingService         │
│  SourceManager (插件+TVBox 统一源管理) · PinyinSearch     │
│  TVBoxManager (CMS/T4/JS 配置 + 测速)                     │
│  MediaStore (收藏/历史/断点/片单/评分，JSON) · DownloadManager │
│  CacheManager (URLCache + 漫画页面文件缓存，256 MiB)       │
├─────────────────────────────────────────────────────────┤
│ Plugin sandbox                                           │
│  PluginRuntime protocol                                  │
│  ├─ QuickJSPluginRuntime → QuickJSEngine (Swift)          │
│  │   → msp_quickjs_bridge.c → vendored QuickJS 2026-06-04 │
│  │   (16 MiB 内存上限, 5 s 中断时限; 无 quickjs-libc)      │
│  └─ JavaScriptCorePluginRuntime (备用, 含直接 fetch() 桥接) │
│  Host fetch: 插件返回 { fetchUrl }, 宿主按清单域名白名单    │
│  校验后取回, 再调插件的 parse* (`PluginManager.fetchable`)  │
│  PluginSubscription (订阅/粘贴导入 + SHA-256 + 签名状态)    │
│  M3UParser (直播频道解析)                                 │
└─────────────────────────────────────────────────────────┘
```

目录结构：

```
MultiSourcePlayer.xcodeproj/        Xcode 工程
MultiSourcePlayer/
  App/          MultiSourcePlayerApp.swift, ContentView.swift
  Models/       Models.swift (MediaItem, Episode, Chapter, MangaPage,
                PublicDomainLibrary.swift（内置公有领域书库：4 本小说，无视频）
                PluginManifest v2, SearchResult, SourceCategory,
                LiveChannel, EPGProgram, …)
  Plugins/      PluginManager.swift, PluginRuntime.swift, QuickJSEngine.swift
                PluginSubscription.swift, M3UParser.swift
                QuickJS/ (vendored QuickJS C 源码 + msp_quickjs_bridge.c/h)
  Playback/     PlaybackSettings.swift, PlayerGestures.swift,
                SourceSwitchSheet.swift
  TVBox/        TVBoxConfig.swift, TVBoxManager.swift
  Novel/        BookModels.swift, NovelLibraryView.swift, NovelReaderView.swift
  Live/         LiveModels.swift, LiveView.swift
  DemoManga/    page1–3.png（本地占位漫画页，已加入工程 Resources）
  Services/     MediaStore.swift, SearchService.swift, CacheManager.swift,
                SourceManager.swift, PinyinSearch.swift, DownloadManager.swift
  Views/        VideoPlayerView, ShortDramaPlayerView, VideoBrowserView,
                MangaLibraryView, SearchView, PluginManagerView, SettingsView,
                SourcesView, HomeView, DesignSystem (共享 UI 组件)
  Assets.xcassets/  Info.plist
Plugins/
  plugin-api.d.ts                   插件 API 的 TypeScript 定义
  Examples/
    sample-public-domain.js         唯一内置示例插件（仅两章占位漫画，无视频）
    sample-manifest.json            示例插件清单（v2：含域名白名单与 SHA-256）
THIRD_PARTY_NOTICES.md              上游项目致谢与许可证说明
```

## 在 Xcode 中打开 / Open in Xcode

1. 需要 macOS + Xcode 15 或更高版本（**本项目不能在 Linux 上编译**，它是 Xcode 工程；本仓库的 Linux 环境只能做文件检查）。
2. 双击 `MultiSourcePlayer.xcodeproj`，或 `open MultiSourcePlayer.xcodeproj`。
3. 选择一个 iOS 17+ 的模拟器或真机，`⌘R` 运行。
4. 首次启动会自动安装内置示例插件（只提供两章占位漫画）。首页、视频、短剧 Tab 初始是空状态，会引导你添加插件或视频源；小说 Tab 可在线下载 4 部公有领域小说；直播 Tab 需要自己导入 M3U。

## 用 GitHub Actions 打 IPA（没有 Mac 也能打）/ Build IPA with GitHub Actions

工程里已经带好了 `.github/workflows/build-ios-ipa.yml` 和共享 Scheme（`MultiSourcePlayer.xcodeproj/xcshareddata/xcschemes/MultiSourcePlayer.xcscheme`），不用自己写工作流。

1. **建仓库并推代码**（在电脑或手机浏览器上都能操作，也可以用 GitHub App）：
   - 在 GitHub 上新建一个仓库，例如 `MultiSourcePlayer`，**不要**勾选“Add a README”（本项目自带 README，勾了会冲突）。
   - 把这个 zip 解压后，把文件夹里的全部内容推上去。命令行做法：
     ```sh
     cd ios-aggregator-player
     git init -b main
     git add .
     git commit -m "MultiSourcePlayer: SwiftUI + QuickJS aggregator player"
     git remote add origin https://github.com/<你的用户名>/MultiSourcePlayer.git
     git push -u origin main
     ```
     也可以在 GitHub 网页上点 “uploading an existing file” 把文件拖上去（注意 `.github` 是隐藏文件夹，拖的时候要确认它也被传上去了）。
2. **跑工作流**：打开仓库页面 → 顶上 **Actions** → 左边 **Build iOS IPA** → 右边 **Run workflow** → **Run workflow**。推到 `main` 分支也会自动跑一次。
3. **下载 IPA**：等跑完（一般几分钟，首次可能 10 分钟左右），打开那次运行的页面，拉到最下面 **Artifacts**，下载 `MultiSourcePlayer-unsigned-ipa`，解压得到 `.ipa` 和 `SHA256SUMS.txt`。Artifact 只保留 30 天，过期了重新跑一次就行。
4. **装到 iPhone 上**：这个 IPA 是**未签名**的，不能直接点开装，必须先自签。办法任选一种：
   - **TrollStore**（iOS 14.0–17.0 部分版本，需设备支持）：直接用 TrollStore 安装未签名 IPA。
   - **AltStore / SideStore / Sideloadly**：用你的 Apple ID 自签后安装，免费账号签的 7 天过期，过期重签一次。
   - **有开发者账号**：用 Xcode 或 `fastlane` 重签后安装。
   - 装好后第一次打开，iPhone 会提示开发者不受信任，去「设置 → 通用 → VPN 与设备管理」里信任你的 Apple ID 再打开。
5. **构建号**：每次运行的构建号就是 Actions 的运行编号（`CURRENT_PROJECT_VERSION`），IPA 文件名里带了它，例如 `MultiSourcePlayer-1.0.0-build12-iOS17-unsigned.ipa`。
6. **失败了咋办**：打开那次运行的页面，点失败的那一步看日志，最常见的是 Xcode 版本问题（工作流优先用 Xcode 16.2，没有就用 runner 自带的最新版）。把报错日志发给开发者，按日志修。

> 注意：GitHub 免费账号每月有 2000 分钟 Actions 额度（公开仓库不限），打一次 IPA 一般只用几分钟，够用。工作流不需要任何 Secret、证书和描述文件。

## 接入 QuickJS / Adding QuickJS via SPM

插件沙箱设计为跑在 **QuickJS**（bellard/quickjs，MIT 协议）里：体积小、无 DOM、无文件系统、无网络，最适合做插件沙箱。

**QuickJS 已接入（vendored）：** 仓库里已 vendor 了完整的 QuickJS C 源码（上游 bellard/quickjs，版本 2026-06-04，MIT 协议），在 `MultiSourcePlayer/Plugins/QuickJS/`（`quickjs.c`、`quickjs.h`、`libregexp.*`、`libunicode.*`、`cutils.*`、`dtoa.*`，附 `module.modulemap`、`LICENSE-QuickJS` / `VERSION-QuickJS`），并通过 `MultiSourcePlayer/MultiSourcePlayer-Bridging-Header.h` + `HEADER_SEARCH_PATHS` 接进工程：`QuickJSEngine.swift`（Swift 侧）→ `msp_quickjs_bridge.c/h`（C 桥接）→ QuickJS 核心。有意**没有** vendor `quickjs-libc`（os/std 模块），这样插件从源码层面就接触不到文件系统和 socket。`PluginRuntimeFactory` 默认就用 QuickJS；`JavaScriptCorePluginRuntime` 仍保留在代码里作为备用运行时（提供直接 `fetch()` 桥接，见下）。

如果以后想改用 SPM 包而不是 vendor 源码：Xcode 菜单 File > Add Package Dependencies…，URL 填 `https://github.com/zqqf16/QuickJS-Swift`（经核查存在的 SPM 包；早期笔记里的 `https://github.com/ctreffs/QuickJS.swift` 未能验证，不要用），把 `QuickJS` product 加到 target，再把 `QuickJSPluginRuntime` 改成调该包的 API 即可，`PluginRuntime` 协议和限流逻辑不用变。

### 沙箱允许什么、不允许什么

| | 允许 | 不允许 |
| --- | --- | --- |
| 网络 | 宿主代为请求：插件返回 `{ fetchUrl }`，宿主用 `URLSession` 取回后调插件的 `parse*` 函数（`PluginManager.fetchable`）；JavaScriptCore 备用运行时另有直接的宿主 `fetch()` 桥接（仅 https，可配白名单、有大小上限） | 直接联网、WebSocket、XMLHttpRequest、原始 socket |
| 文件 | — | 读写文件系统、`require`/`import` 宿主文件 |
| 代码 | 插件自带源码，加载时求值一次 | `eval` 任意宿主代码、访问宿主对象、访问其他插件 |
| 资源 | 单次调用 ≤ 10 秒；源码 ≤ 2 MiB；单次返回 ≤ 1 MiB；每次调用 ≤ 8 次 fetch | 超时后运行时直接销毁，下次调用用全新上下文 |

## 写一个插件 / Writing a plugin

1. 复制 `Plugins/Examples/sample-public-domain.js` 和 `sample-manifest.json`，改 `id`、`name`、`version`、`author`。清单 v2 可选字段：`pluginType`（video / shortdrama / comic / live / novel）、`allowedDomains`（插件能联网的域名白名单；留空 = 不能联网）、`sha256`（源码的 SHA-256，安装时校验）、`ed25519Signature`（作者签名，选填）。
2. 按 `Plugins/plugin-api.d.ts` 实现这些函数（全部返回 Promise）：
   `categories()`、`search(query)`、`list(category, page)`、`detail(id)`、`episodes(id)`、`chapters(id)`、`playUrl(episodeId)`、`pages(chapterId)`。
3. 需要联网时只用 `fetch(url)`（https），不要用别的网络 API。
4. 在应用里打开「我的 → 插件管理 → 添加 → 从文件安装」，选 `.js` 文件（同名 `.json` 清单要放在旁边）。
5. 只写你有权使用的来源；遵守版权和目标站点的使用条款。

示例插件（节选思路）：`search` 在本地数组里按标题/作者/标签过滤；`pages` 返回占位图 URL（示例插件不提供视频，`episodes()` 返回空数组）。完整代码见 `Plugins/Examples/sample-public-domain.js`。

## 许可证 / License

本项目采用 **GNU General Public License v3.0 (GPL-3.0)**。完整文本见根目录 `LICENSE` 文件；每个源码文件头都有 SPDX 标识（`SPDX-License-Identifier: GPL-3.0-only`）。上游项目致谢与许可证说明见 `THIRD_PARTY_NOTICES.md`（iDuanJu、映匣、映匣 iOS、QuickJS）。

This project is licensed under the **GNU General Public License v3.0**. See `LICENSE` for the full text.

## 演示内容说明 / Demo-only content

- 视频：无。原来内置的 9 部公有领域电影和示例插件里的演示视频（Big Buck Bunny / Sintel / Tears of Steel）已于 2026-12-02 全部移除。
- 漫画：示例插件里的两章占位漫画，`https://picsum.photos/seed/…` 占位图，仅用于演示阅读器。
- 小说：4 部公有领域小说（见「公有领域书库」一节）。
- 除此之外没有任何内置内容源、账号、Token 或凭据。
