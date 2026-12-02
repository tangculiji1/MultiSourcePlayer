# MultiSourcePlayer Android — 第三方说明与许可证审计

本文件是 Android 版 Fork 的许可证审计结论。上游为映匣（YingXia）
`vict1238/YingXia`，版本 2.3.2（head `b47af95`，"Release Android v2.3.2
with offline TV remote keyboard"），顶层 LICENSE 为 GPL-3.0，本工程整体
GPL-3.0。以下结论基于对上游仓库的只读核查（2026-12-02）。

## 可用（GPL-3.0 兼容，已保留）

| 组件 | 许可证 | 说明 |
| --- | --- | --- |
| 映匣 Android 应用层 `native_android_client/lib/`、`android/` 等 | GPL-3.0-or-later | 上游自有代码，`THIRD_PARTY_NOTICES.md` 有完整说明 |
| Go 核心 `native_android_core/`（除以下排除项） | GPL-3.0-or-later | 含 7 个播放解析器配置（框架能力） |
| Go 依赖：antchfx/htmlquery 1.3.7、antchfx/xpath 1.3.9、ohler55/ojg 1.28.7 | MIT | 见 `licenses/go/` |
| Go 依赖：golang/groupcache、golang.org/x/mobile、x/net、x/text | BSD | 见 `licenses/go/` |
| go-pinyin 0.21.0 | MIT | `licenses/go/github.com/mozillazg/go-pinyin/LICENSE` |
| KazumiRules 快照 `2fa4d286`（16 条动漫规则） | MIT（Predidit，2024） | 规则本身已随来源清空而不再内置；见下文 |
| Flutter / Dart（含 63 个 pub 包，见 `licenses/pub-license-manifest.json`） | BSD 风格 | 原文见 `licenses/flutter/`、`licenses/pub/` |
| media_kit / media_kit_video（`vendor/media_kit_video`，本地修改版） | MIT | 含 FSR 超分 Surface 修改 |
| media_kit 原生播放器（mpv + FFmpeg 6.0，`--disable-gpl --disable-nonfree --enable-version3`） | LGPL-2.1-or-later（mpv）/ LGPL-3.0（FFmpeg） | 不使用 `encoders-gpl`；配方见 `licenses/native/` |
| AMD FidelityFX-FSR 1 着色器移植 | MIT（AMD，2021） | `assets/shaders/`、`licenses/fsr1/` |
| 88lin/video_vip 3.2.9 的配置参考 | GPL-3.0 | 只读取配置字段，未嵌入其程序 |

## 已排除（不进本 Fork）

- `licenses/native/` 下的 mpv/FFmpeg 源码压缩包（`mpv-*.zip`、
  `libmpv-*-build-*.zip`、`ffmpeg-6.0.tar.xz`）、Windows 专用
  `Microsoft-VC-Runtime-License.docx`：源码快照/Windows 专属，不参与
  Android 构建，上游 URL 有记录，需要时另取。
- `native_android_client/android/app/libs/yingxia_core.aar`：上游预编
  的 AAR，本 Fork 改为 CI 从源码现打。
- `native_android_client/vendor/media_kit_video/example/`：示例工程，
  与本应用无关。
- `native_android_core/internal/engine/fixturedata/`：fixture 构建用的
  合成媒体（`.webm`/`.ts`），仅 `native_fixture` 标签构建才用，正式
  AAR 不需要。
- `evidence/`（两处）：上游 QA 证据与构建记录，不参与构建。
- 5 张 `ic_launcher.png`、Gradle wrapper jar：二进制文件不进仓库，
  CI 构建时分别从上游 raw 与 gradle/gradle 官方取（见工作流）。
- Windows 专属组件（ANGLE、Microsoft VC runtime、SwiftShader 等）：
  只在上游 Windows 版里出现，不进入 Android APK。

## 本 Fork 的改动

1. **清空内置来源**：`providers.json`（17 个：无损云 + 16 Kazumi
   规则）与 `reviewed_sources.json`（30 个 CMS） 的 `providers` 列表
   置空；`sources.json` 的目录（无损云）改为 example.com 占位地址，
   7 个解析器保留。另将 `providers.go` 的 `validateRegistry` 改为允
   许空注册表（上游要求至少 1 个来源，否则启动报错）。
2. **改名**：包名 `com.yingxia.yingxia_native` →
   `com.multisourceplayer.app`（含 fixture 变体），`MainActivity` 包
   同步移动；应用名「映匣」→ `MultiSourcePlayer`；Dart 内可见文案
   同步改名。内部 Dart 包名 `yingxia_native`、MethodChannel
   `yingxia/core`、Go 侧包名未动（用户不可见，改动风险大于收益）。
3. **构建方式**：上游用 Windows PowerShell 脚本 + 外置工具目录；
   本 Fork 改为 GitHub Actions（Linux，见
   `.github/workflows/build-android-apk.yml`），Go AAR 与 Flutter APK
   都在 CI 里现打；签名暂用 CI 现生成的临时 key（正式发布前必须换）。

## 注意事项

- 仓库内无不明来源二进制（已核查：无 `.xcframework`/`.a`/`.jar`（除
  构建时下载的 Gradle wrapper 外）/`.so` 预编译件进入本 Fork）。
- 上游 `releases/` 目录的已发布 APK 不在本 Fork 内；本 Fork 的 APK
  一律由 CI 从源码构建。
- 本 Fork 不捆绑任何片源、订阅、规则响应或 HTTP 缓存；用户在应用内
  自行添加来源。
