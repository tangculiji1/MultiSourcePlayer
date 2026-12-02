# MultiSourcePlayer — Android 版

本目录是 MultiSourcePlayer 的 Android 客户端，基于映匣（YingXia）Android
原生版 2.3.2（`vict1238/YingXia`，GPL-3.0-or-later）改的。Flutter 应用 +
Go 核心库（gomobile 打成 AAR 给 Flutter 用），最低 Android 8.0（API 26），
通用 APK 含 arm64-v8a、armeabi-v7a、x86_64 三种 ABI。

## 和上游的不同

- **不捆绑任何片源**：上游内置 47 个来源（1 个无损云目录 + 16 个 Kazumi
  动漫规则 + 30 个 CMS 站点），本 Fork 已全部清空。`providers.json`、
  `reviewed_sources.json` 的来源列表为空，`sources.json` 的目录改为占位
  地址（example.com），`validateRegistry` 改为允许空注册表。装好后来源
  列表是空的，用户在「来源管理」里自己添加。
- **包名与应用名**：包名 `com.multisourceplayer.app`，应用名
  `MultiSourcePlayer`（上游是 `com.yingxia.yingxia_native` / 映匣）。
- **播放解析器保留**：`sources.json` 里的 7 个解析服务（麒麟、TXNQ、
  七哥、fongmi、冰豆、HLS、Player-JY）保留，它们是播放地址解析用的
  框架能力，不是内容目录；用户自己加 CMS 源后靠它们解析播放地址。
- **JS 爬虫站暂不支持**：上游 Go 核心没有 JS 运行时，TVBox type-3
  JS 站（如红果/西饭/河马的 `.js` 爬虫）目前播不了；CMS 源可以播。
  后续如需支持，要给 Go 核心接一个 JS 引擎（例如 goja），是另外的工作。
- **i短剧短剧插件未移植**：iOS 版的短剧插件是 Swift + QuickJS 写的，
  移植到 Dart/Go 是另外的大活，本版不含短剧 Tab，只有映匣原有的功能。

## 构建

GitHub Actions（`.github/workflows/build-android-apk.yml`，跑在
`android-base` 分支）：Go 1.27.2 打 AAR → Flutter 3.47.7 打 release APK，
产物 `MultiSourcePlayer-android-apk`，保留 30 天。

本地构建（需 Flutter 3.47.7、Go 1.27.2、JDK 17、Android SDK 36、NDK
28.2.13676358）：

```sh
# 1. 打 Go 核心 AAR
cd android/native_android_core
go build -o /tmp/gomobile golang.org/x/mobile/cmd/gomobile
go build -o /tmp/gobind golang.org/x/mobile/cmd/gobind
/tmp/gomobile bind -target=android/arm64,android/amd64,android/arm \
  -androidapi=26 -trimpath -ldflags=-s -w -o build/yingxia_core.aar .

# 2. 准备客户端（AAR、图标、Gradle wrapper jar 均不进仓库，构建时取）
cp build/yingxia_core.aar ../native_android_client/android/app/libs/
# 5 张 ic_launcher.png 从上游 raw 取；gradle-wrapper.jar 从 gradle/gradle 取

# 3. 签名 + 打 APK
cd ../native_android_client
flutter pub get
flutter build apk --release --target-platform android-arm,android-arm64,android-x64
```

release 构建需要签名 properties（`YINGXIA_ANDROID_KEY_PROPERTIES` 指向的
key.properties）。CI 现在用的是现生成的临时 key；正式发布前必须换成
妥善保管的正式 key，否则换 key 后用户要卸载重装。

## 使用

装好后去「来源管理」添加自己的源（支持手动添加 CMS 源地址、测速、
启停、分组）。推荐源链接（和 iOS 版同一个）：

- 映匣视频源 `https://bright-harbor.pages.dev/v1/tvbox.json`
  （内含 4 个 type-3 JS 站 + 直播源；注意 JS 站本版播不了，CMS 格式的
  源才可以）

许可证见 `THIRD_PARTY_NOTICES.md`；本工程整体 GPL-3.0。
