# Third-Party Notices

MultiSourcePlayer is licensed under the GNU General Public License v3.0
(GPL-3.0, see `LICENSE`). This file records the upstream projects whose
*feature ideas* were re-implemented in this app's own Swift code, and the
third-party code that is actually bundled.

**Important: no upstream source files were copied verbatim into this
project, and no upstream content-source lists, plugin subscription URLs,
or scrapers were bundled.** Every feature listed below was re-implemented
from scratch in this repository's Swift code, based on the upstream
projects' public descriptions (READMEs / feature lists). The app still
ships with no real content sources — only the bundled public-domain
sample plugin.

## iDuanJu (i短剧)

- Project: https://github.com/my-name-is-alan/iDuanJu
- License: GNU General Public License v3.0 (GPL-3.0)
- Description: "免费开源的 iOS 多源短剧/视频/漫画/Telegram 聚合播放器
  （SwiftUI + QuickJS 插件沙箱）。GPL-3.0，禁止付费分发。"
- Features re-implemented here (own code, no upstream code copied):
  - idj1-style plugin system: single-file JS plugin, QuickJS sandbox,
    manifest-declared domains only, SHA-256 pin on install, optional
    Ed25519 author signature field (`PluginManifest` v2 fields,
    `DomainAllowlist`, `PluginSubscription.swift`).
  - Plugin subscription lists, manual paste import, link import,
    M3U import (`PluginSubscription.swift`, `M3UParser.swift`).
  - TVBox config model: CMS / T4 / JS / Python types, source speed
    test, unified detail/player routing (`TVBox/TVBoxConfig.swift`,
    `TVBox/TVBoxManager.swift`). JAR execution and Python/Node
    runtimes are NOT implemented (see README, out of scope).
  - Novel reading: local TXT/EPUB import, Legado-compatible
    book-source rule model, paging/scrolling, font/theme, offline
    cache, TTS (`Novel/BookModels.swift`, `NovelLibraryView.swift`,
    `NovelReaderView.swift`).
  - Manga: vertical immersive reading, horizontal paging,
    continuous chapter loading, progress, favorites (pre-existing
    `MangaLibraryView.swift`, extended by the same patterns).
  - Playback gestures: tap show/hide, double-tap seek, long-press
    temporary speed, swipe brightness/volume, pinch zoom fit/fill
    (`Playback/PlayerGestures.swift`, `VideoPlayerView.swift`,
    `ShortDramaPlayerView.swift`).
  - Utilities: PiP, auto-play next, speed/aspect memory, sleep
    timer, danmaku style settings, audio/subtitle switching,
    favorites, resume (`Playback/PlaybackSettings.swift`).
  - GPU sharpening: implemented as a Core Image sharpening
    approximation (`VideoUpscale`), not the upstream MPVKit path.
  - Playback kernels: this app uses iOS AVPlayer only. The upstream
    MPVKit (LGPL libmpv + FFmpeg) option is NOT integrated.

## YingXia (映匣)

- Project: https://github.com/vict1238/YingXia
- License: GNU General Public License v3.0 or later (GPL-3.0-or-later)
- Description: multi-source video search/playback app (Go/Flutter,
  Windows/Android).
- Features re-implemented here (own code, no upstream code copied):
  - Search with Chinese approximate title matching, pinyin and
    initials (`Services/PinyinSearch.swift`); search shows per-source
    progress, is cancellable, and prioritises accessible results
    (`Services/SearchService.swift`, `Views/SearchView.swift`).
  - Source management: enable/disable, speed test, update, custom
    CMS interfaces (`Services/SourceManager.swift`,
    `Views/SourcesView.swift`, `TVBox/`).
  - Playback/resume: shared volume/speed/aspect/seek/cache/upscale
    settings, favorites/history remember episode + breakpoint, clear
    history clears breakpoints but keeps favorites
    (`Services/MediaStore.swift`, `Playback/PlaybackSettings.swift`).
  - Cache / source switching: on playback stall, offer switching to
    another source for the same title and resume from the current
    position (`Playback/SourceSwitchSheet.swift`,
    `VideoPlayerView.swift` `onStalled`).
  - HLS ad-skip based on manifest markers, can be turned off
    (`AdSkip` in `Playback/PlaybackSettings.swift`, default off;
    only segments explicitly marked as ads in the HLS manifest are
    skipped — no heuristic ad detection).
  - Optional upscale off/light/enhanced, default off, max 1920x1080,
    auto-downgrade under render pressure (implemented via Core Image
    sharpening, `VideoUpscale`).
- NOT bundled: YingXia's 47 CMS source interfaces. This app ships no
  source list at all; users add their own CMS configs one at a time.

## YingXia iOS (映匣 iOS) — ideas only, no code

- Project: https://github.com/fei256/yingxiaios
- License: mixed (based on jo32/tvbox-silicon, FFmpeg GPL/nonfree,
  AV3A not GPL).
- **No code was copied from this repository.** Only feature ideas
  from its README were taken: SwiftUI + QuickJS + KSPlayer-style
  playback, danmaku, offline subtitles. Playback in this app is
  AVPlayer only; danmaku is settings-only (no danmaku source);
  subtitles use the AVPlayer media-selection track picker.

## QuickJS (vendored engine)

- Project: https://bellard.org/quickjs/ (Fabrice Bellard)
- License: MIT (see `MultiSourcePlayer/Plugins/QuickJS/LICENSE-QuickJS`)
- Version vendored: 2026-06-04 (see `VERSION-QuickJS`).
- The QuickJS C sources in `MultiSourcePlayer/Plugins/QuickJS/` are
  upstream code, used unmodified except for the app's own bridge
  files (`msp_quickjs_bridge.c/.h`, GPL-3.0-only). `quickjs-libc`
  is deliberately NOT vendored, so plugins have no file/process/
  timer/socket API.

## Other bundled content

- Sample videos: Big Buck Bunny / Sintel / Tears of Steel, Blender
  Foundation open movies (Creative Commons), served from Google's
  public sample bucket. Placeholder manga pages: picsum.photos.
  Both are demo-only and referenced, not redistributed, except for
  three local placeholder PNGs in `MultiSourcePlayer/DemoManga/`.
