// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Plugin manager UI

/// Install, enable/disable and remove plugins.
///
/// Adding a plugin has one front door now: "从剪贴板粘贴" reads the
/// clipboard once (only on tap — never on appear) and `SmartPaste`
/// routes the content to the right importer: a `.js` link installs
/// directly, a `subscription.json` link/text installs an i短剧
/// subscription, an M3U link/text imports live channels, and a generic
/// subscription JSON is validated. Manual file / URL / paste flows
/// remain for everything else. The sample plugin is listed like any
/// other plugin and can be removed.
///
/// The "推荐订阅" card suggests the community i短剧 plugin index:
/// subscribing only saves its URL, and the picker sheet then lets
/// the user install plugins one by one instead of downloading all
/// of them at once.
struct PluginManagerView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @Environment(\.dismiss) private var dismiss

    @State private var showingImporter = false
    @State private var showingURLInstall = false
    @State private var showingSubscriptionSheet = false
    @State private var showingM3UImporter = false
    @State private var showingIDuanJuSheet = false
    @State private var showingIDuanJuPicker = false
    @AppStorage("iduanju.subscription.url") private var iduanjuSubscriptionURLString: String?
    @State private var iduanjuText = ""
    @State private var subscriptionText = ""
    @State private var urlString = ""
    @State private var manifestText = ""
    @State private var message: String?
    @State private var messageIsError = false
    @State private var isInstalling = false

    var body: some View {
        NavigationStack {
            List {
                Section("当前引擎") {
                    Text(pluginManager.engineName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if !PluginRuntimeFactory.usesQuickJS {
                        Text("通用插件跑在 JavaScriptCore 运行时；TVBox JS 站点跑在映匣自带的 QuickJS 爬虫运行时； i短剧插件跑在 i短剧兼容运行时。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if pluginManager.plugins.isEmpty {
                    guidedEmptyState
                }

                Section("已安装插件") {
                    if pluginManager.plugins.isEmpty {
                        Text("没有安装插件").foregroundStyle(.secondary)
                    }
                    ForEach(pluginManager.plugins) { plugin in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(plugin.manifest.name).font(.headline)
                                Text("v\(plugin.manifest.version)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { plugin.isEnabled },
                                    set: { pluginManager.setEnabled(plugin, enabled: $0) }
                                ))
                                .labelsHidden()
                            }
                            Text(plugin.manifest.description)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("\(plugin.manifest.kinds.map(\.displayName).joined(separator: " · ")) · \(plugin.manifest.author) · \(plugin.manifest.license)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                pluginManager.remove(plugin)
                                setMessage("已删除插件：\(plugin.manifest.name)", isError: false)
                            }
                        }
                    }
                }

                Section("推荐订阅") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(RecommendedIDuanJuSubscription.name)
                            .font(.headline)
                        Text(RecommendedIDuanJuSubscription.url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("订阅只保存这个地址，不会一次装上全部插件。点开后自己挑要装的插件，列表每次打开都会重新拉取，跟着发布者更新。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button(isIDuanJuSubscribed ? "打开挑选插件" : "订阅并挑选插件") {
                                iduanjuSubscriptionURLString = RecommendedIDuanJuSubscription.url.absoluteString
                                showingIDuanJuPicker = true
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Palette.accent, in: Capsule())
                            if isIDuanJuSubscribed {
                                Button("取消订阅", role: .destructive) {
                                    iduanjuSubscriptionURLString = nil
                                }
                                .font(.system(size: 14))
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(.vertical, 4)
                }

                Section("订阅导入") {
                    Button("i短剧插件订阅（subscription.json）…") { showingIDuanJuSheet = true }
                    Button("粘贴订阅 JSON…") { showingSubscriptionSheet = true }
                    Button("导入 M3U 直播列表…") { showingM3UImporter = true }
                    Text("i短剧订阅会下载每个 .idjplugin 并安装，插件跑在独立的兼容运行时里（host.http / host.crypto 等）。本应用自己的订阅 JSON 只验证插件清单，不安装插件；M3U 导入的频道保存在本地，在「直播」Tab 查看。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("版权提示") {
                    Text("插件必须尊重版权和各网站的使用条款。本应用不自带任何视频，只内置一个提供占位漫画的示例插件。安装来路不明的插件有风险：插件只能在沙箱里运行，但仍请只安装你信任的来源。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let message {
                    Section {
                        Label(message, systemImage: messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(messageIsError ? Palette.rose : .primary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { ScreenBackdrop() }
            .modifier(MessageHapticsModifier(isError: messageIsError, trigger: message))
            .navigationTitle("插件管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("添加") {
                        Button("从剪贴板粘贴") { Task { await smartPaste() } }
                        Button("从文件安装（可多选）") { showingImporter = true }
                        Button("从 URL 安装") { showingURLInstall = true }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [UTType(filenameExtension: "js") ?? .plainText, UTType.json],
                allowsMultipleSelection: true
            ) { result in
                Task { await installFromFiles(result) }
            }
            .fileImporter(
                isPresented: $showingM3UImporter,
                allowedContentTypes: [UTType(filenameExtension: "m3u") ?? .plainText],
                allowsMultipleSelection: false
            ) { result in
                Task { await importM3U(result) }
            }
            .sheet(isPresented: $showingSubscriptionSheet) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("粘贴订阅 JSON（{\"plugins\": […]} 格式）。只验证清单，不安装插件。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $subscriptionText)
                            .font(.system(.body, design: .monospaced))
                            .border(.secondary)
                    }
                    .padding()
                    .navigationTitle("粘贴订阅 JSON")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showingSubscriptionSheet = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("导入") {
                                if importSubscription(subscriptionText) {
                                    showingSubscriptionSheet = false
                                }
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showingIDuanJuSheet) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("粘贴 i短剧 订阅地址（…/subscription.json）或整份订阅 JSON。填地址时会依次下载其中的 .idjplugin 并安装；填 JSON 时插件包需使用绝对地址。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $iduanjuText)
                            .font(.system(.body, design: .monospaced))
                            .border(.secondary)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if isInstalling {
                            ProgressView("正在安装…")
                        }
                    }
                    .padding()
                    .navigationTitle("i短剧 插件订阅")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showingIDuanJuSheet = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("导入") {
                                Task { await importIDuanJuSubscription(iduanjuText) }
                            }
                            .disabled(isInstalling || iduanjuText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingIDuanJuPicker) {
                IDuanJuPickerSheet(subscriptionURL: RecommendedIDuanJuSubscription.url)
            }
            .alert("从 URL 安装插件", isPresented: $showingURLInstall) {
                TextField("https://…/main.js", text: $urlString)
                    .textInputAutocapitalization(.never)
                TextField("插件 ID（manifest 中的 id）", text: $manifestText)
                    .textInputAutocapitalization(.never)
                Button("取消", role: .cancel) {}
                Button("安装") {
                    Task { await installFromURLString(urlString, manifestId: manifestText) }
                }
            } message: {
                Text("只支持 https 链接。安装时需要同时提供该插件的 manifest（id、名称、版本等），见 Plugins/Examples/sample-manifest.json 的格式。")
            }
        }
    }

    // MARK: - Guided empty state

    /// First-run guide: three steps, each one a button.
    private var guidedEmptyState: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("还没有插件", systemImage: "puzzlepiece.extension")
                    .font(.headline)
                Text("复制一个插件链接、订阅地址或 M3U 链接，然后点下面的按钮，应用会自动识别并安装。也可以直接从文件安装 .js 插件（可多选）。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("从剪贴板粘贴") { Task { await smartPaste() } }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Palette.accent, in: Capsule())
                    Button("从文件安装") { showingImporter = true }
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.6))
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Feedback

    private func setMessage(_ text: String, isError: Bool) {
        message = text
        messageIsError = isError
    }

    private var isIDuanJuSubscribed: Bool {
        iduanjuSubscriptionURLString == RecommendedIDuanJuSubscription.url.absoluteString
    }

    // MARK: - Smart paste

    /// Read the clipboard once (only ever called from a tap) and route
    /// its content to the right importer.
    @MainActor
    private func smartPaste() async {
        guard let text = SmartPaste.clipboardText(), !text.isEmpty else {
            setMessage("剪贴板是空的。先复制一个插件链接、订阅或 M3U 链接。", isError: true)
            return
        }
        switch SmartPaste.detect(text) {
        case .pluginJSURL(let url), .httpURL(let url):
            await installFromURL(url, manifestId: "")
        case .iduanjuSubscriptionURL(let url):
            await importIDuanJuSubscription(url.absoluteString)
        case .jsonURL(let url):
            await importSubscriptionJSON(from: url)
        case .subscriptionJSON:
            if (try? IDuanJuImporter.parse(text.data(using: .utf8) ?? Data())) != nil {
                await importIDuanJuSubscription(text)
            } else if importSubscription(text) {
                // Validated; the message is set inside.
            }
        case .m3uURL(let url):
            await importM3UFromURL(url)
        case .m3uText:
            importM3UText(text)
        case .tvBoxConfig:
            setMessage("这是 TVBox 配置，不是插件。请到「我的 → 来源管理」里粘贴导入。", isError: false)
        case .unknown:
            setMessage("剪贴板里没有可识别的插件、订阅或 M3U 内容。复制 .js 插件链接、subscription.json 或 M3U 链接后再试。", isError: true)
        }
    }

    /// Fetch a JSON link and treat it as a subscription: i短剧 first,
    /// then the app's own subscription format.
    @MainActor
    private func importSubscriptionJSON(from url: URL) async {
        guard await SmartPaste.reachable(url) else {
            setMessage("连不上这个地址（\(url.host ?? url.absoluteString)），检查链接或网络后再试。", isError: true)
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let text = String(data: data, encoding: .utf8) else {
                setMessage("这个链接返回的不是文本。", isError: true)
                return
            }
            if (try? IDuanJuImporter.parse(data)) != nil {
                await importIDuanJuSubscription(text)
            } else {
                _ = importSubscription(text)
            }
        } catch {
            setMessage("订阅获取失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Subscription / M3U import

    /// Import an i短剧 subscription: either a URL ending in
    /// `subscription.json` (packages are then downloaded) or the pasted
    /// document itself (packages must use absolute URLs).
    @MainActor
    private func importIDuanJuSubscription(_ input: String) async {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isInstalling else { return }
        isInstalling = true
        defer { isInstalling = false }
        do {
            var entries: [IDuanJuSubscriptionEntry] = []
            var base: URL?
            if let url = URL(string: input), let scheme = url.scheme, scheme.lowercased().hasPrefix("http") {
                guard await SmartPaste.reachable(url) else {
                    setMessage("连不上订阅地址（\(url.host ?? url.absoluteString)），检查链接或网络后再试。", isError: true)
                    return
                }
                let (data, _) = try await URLSession.shared.data(from: url)
                let document = try IDuanJuImporter.parse(data)
                entries = document.plugins
                base = url.deletingLastPathComponent()
            } else {
                guard let data = input.data(using: .utf8) else {
                    setMessage("订阅内容不是文本。", isError: true)
                    return
                }
                let document = try IDuanJuImporter.parse(data)
                entries = document.plugins
                base = nil
            }

            var installed: [String] = []
            var updated: [String] = []
            var failures: [String] = []
            for entry in entries {
                do {
                    let existed = pluginManager.plugins.contains { $0.manifest.name == entry.name }
                    let plugin = try await IDuanJuImporter.install(
                        entry: entry,
                        base: base,
                        pluginManager: pluginManager
                    )
                    if existed { updated.append(plugin.manifest.name) } else { installed.append(plugin.manifest.name) }
                } catch {
                    failures.append("\(entry.name)：\(error.localizedDescription)")
                }
            }

            if installed.isEmpty && updated.isEmpty {
                setMessage("i短剧 订阅没有装上任何插件。\n" + failures.prefix(4).joined(separator: "\n"), isError: true)
            } else {
                var summary = ""
                if !installed.isEmpty { summary += "已安装 \(installed.count) 个 i短剧 插件（\(installed.joined(separator: "、"))）" }
                if !updated.isEmpty {
                    if !summary.isEmpty { summary += "\n" }
                    summary += "已更新 \(updated.count) 个（\(updated.joined(separator: "、"))）"
                }
                if !failures.isEmpty {
                    summary += "\n失败 \(failures.count) 个：" + failures.prefix(4).joined(separator: "\n")
                }
                setMessage(summary, isError: !failures.isEmpty && installed.isEmpty && updated.isEmpty)
                iduanjuText = ""
                showingIDuanJuSheet = false
            }
        } catch {
            setMessage("i短剧 订阅导入失败：\(error.localizedDescription)", isError: true)
        }
    }

    /// Validate a pasted subscription JSON. Only the manifests are
    /// verified and listed — nothing is installed, because a
    /// subscription carries no plugin source. Returns true on success
    /// (the sheet closes only then, so an error stays visible).
    private func importSubscription(_ text: String) -> Bool {
        do {
            let manifests = try PluginSubscription.importFromPaste(text)
            let names = manifests.map(\.name).joined(separator: "、")
            setMessage("已验证 \(manifests.count) 个插件清单（\(names)），需另行安装 .js 源码。", isError: false)
            subscriptionText = ""
            return true
        } catch {
            setMessage("订阅导入失败：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    private func importM3U(_ result: Result<[URL], Error>) async {
        do {
            let urls = try result.get()
            guard let m3uURL = urls.first else { return }
            guard m3uURL.startAccessingSecurityScopedResource() else {
                setMessage("无法读取选择的文件。", isError: true)
                return
            }
            defer { m3uURL.stopAccessingSecurityScopedResource() }
            let data = try Data(contentsOf: m3uURL)
            let channels = M3UParser.parse(data: data)
            try M3UChannelStore.save(channels)
            setMessage("已导入 \(channels.count) 个直播频道（在「直播」Tab 查看）", isError: false)
        } catch {
            setMessage("M3U 导入失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func importM3UText(_ text: String) {
        guard let data = text.data(using: .utf8) else {
            setMessage("M3U 内容不是文本。", isError: true)
            return
        }
        do {
            let channels = M3UParser.parse(data: data)
            try M3UChannelStore.save(channels)
            setMessage("已导入 \(channels.count) 个直播频道（在「直播」Tab 查看）", isError: false)
        } catch {
            setMessage("M3U 导入失败：\(error.localizedDescription)", isError: true)
        }
    }

    @MainActor
    private func importM3UFromURL(_ url: URL) async {
        guard await SmartPaste.reachable(url) else {
            setMessage("连不上这个地址（\(url.host ?? url.absoluteString)），检查链接或网络后再试。", isError: true)
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let channels = M3UParser.parse(data: data)
            try M3UChannelStore.save(channels)
            setMessage("已导入 \(channels.count) 个直播频道（在「直播」Tab 查看）", isError: false)
        } catch {
            setMessage("M3U 导入失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Install flows

    /// Batch file install: every `.js` file the user picked is
    /// installed; each needs its manifest next to it with the same
    /// base name, e.g. `my-plugin.js` + `my-plugin.json`. The summary
    /// tells new installs apart from updates of an existing plugin.
    private func installFromFiles(_ result: Result<[URL], Error>) async {
        do {
            let urls = try result.get()
            let jsURLs = urls.filter { $0.pathExtension.lowercased() == "js" }
            guard !jsURLs.isEmpty else {
                setMessage("请选择 .js 插件文件（可多选）；只选 .json 清单装不上插件。", isError: true)
                return
            }
            var installed: [String] = []
            var updated: [String] = []
            var failures: [String] = []
            for jsURL in jsURLs {
                guard jsURL.startAccessingSecurityScopedResource() else {
                    failures.append("\(jsURL.lastPathComponent)：无法读取文件")
                    continue
                }
                defer { jsURL.stopAccessingSecurityScopedResource() }
                do {
                    let source = try String(contentsOf: jsURL, encoding: .utf8)
                    let manifestURL = jsURL.deletingPathExtension().appendingPathExtension("json")
                    let manifestData = try Data(contentsOf: manifestURL)
                    let manifest = try JSONDecoder().decode(PluginManifest.self, from: manifestData)
                    let existed = pluginManager.plugins.contains { $0.id == manifest.id }
                    let installedPlugin = try pluginManager.install(source: source, manifest: manifest)
                    if existed { updated.append(installedPlugin.manifest.name) } else { installed.append(installedPlugin.manifest.name) }
                } catch {
                    failures.append("\(jsURL.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            var summary = ""
            if !installed.isEmpty { summary += "已安装 \(installed.count) 个插件（\(installed.joined(separator: "、"))）" }
            if !updated.isEmpty {
                if !summary.isEmpty { summary += "\n" }
                summary += "已更新 \(updated.count) 个（\(updated.joined(separator: "、"))）"
            }
            if !failures.isEmpty {
                if !summary.isEmpty { summary += "\n" }
                summary += "失败 \(failures.count) 个：" + failures.prefix(4).joined(separator: "\n")
            }
            if summary.isEmpty { summary = "没有装上任何插件。" }
            setMessage(summary, isError: installed.isEmpty && updated.isEmpty)
        } catch {
            setMessage("安装失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func installFromURLString(_ raw: String, manifestId: String) async {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            setMessage("URL 无效。", isError: true)
            return
        }
        await installFromURL(url, manifestId: manifestId)
    }

    /// Install one plugin from an https URL. A HEAD request runs first
    /// so a dead link fails fast with a clear error instead of hanging
    /// the install; an already-installed id is reported as an update.
    private func installFromURL(_ url: URL, manifestId: String) async {
        isInstalling = true
        defer { isInstalling = false }
        guard await SmartPaste.reachable(url) else {
            setMessage("连不上这个地址（\(url.host ?? url.absoluteString)），检查链接或网络后再试。", isError: true)
            return
        }
        // URL installs need a manifest. For now the manifest is built
        // from the id the user typed; authors should ship a manifest
        // JSON next to their .js file — see README "Writing a plugin".
        let fallbackId = url.deletingPathExtension().lastPathComponent
        let manifest = PluginManifest(
            id: manifestId.isEmpty ? fallbackId : manifestId,
            name: manifestId.isEmpty ? fallbackId : manifestId,
            version: "0.1.0",
            author: "unknown",
            description: "从 URL 安装的插件（请在 manifest 中补充完整信息）。",
            kinds: [.video]
        )
        let existed = pluginManager.plugins.contains { $0.id == manifest.id }
        do {
            let installed = try await pluginManager.install(fromRemoteJS: url, manifest: manifest)
            setMessage(existed ? "已更新插件：\(installed.manifest.name)" : "已安装插件：\(installed.manifest.name)", isError: false)
        } catch {
            setMessage("安装失败：\(error.localizedDescription)", isError: true)
        }
    }
}
// MARK: - i短剧 subscription picker

/// Pick plugins from a subscribed i短剧 index one by one, instead of
/// installing the whole index at once. The document is fetched from
/// the subscription URL every time the sheet opens, so the list follows
/// the publisher's updates; nothing is downloaded until the user taps
/// 安装 on a row. A plugin whose id or name is already installed shows
/// 已安装 instead of a button.
struct IDuanJuPickerSheet: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @Environment(\.dismiss) private var dismiss

    var subscriptionURL: URL

    @State private var entries: [IDuanJuSubscriptionEntry] = []
    @State private var documentName: String?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var installingIds: Set<String> = []
    @State private var installErrors: [String: String] = [:]

    /// The subscription URL's own directory, used to resolve the
    /// relative `manifest` paths in the document.
    private var base: URL { subscriptionURL.deletingLastPathComponent() }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && entries.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在拉取订阅…").foregroundStyle(.secondary)
                    }
                } else if let loadError, entries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(Palette.rose)
                        Text(loadError)
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                        Button("重试") { Task { await load() } }
                    }
                    .padding()
                } else {
                    List(entries) { entry in
                        pickerRow(entry)
                    }
                }
            }
            .navigationTitle(documentName ?? RecommendedIDuanJuSubscription.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                }
            }
            .task { await load() }
        }
    }

    private func pickerRow(_ entry: IDuanJuSubscriptionEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.name).font(.headline)
                if let version = entry.version, !version.isEmpty {
                    Text("v\(version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if entry.adult == true {
                    Text("成人")
                        .font(.caption2)
                        .foregroundStyle(Palette.rose)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.rose.opacity(0.15), in: Capsule())
                }
                Spacer()
                if isInstalled(entry) {
                    Text("已安装")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if installingIds.contains(entry.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button("安装") { Task { await install(entry) } }
                        .font(.system(size: 14, weight: .semibold))
                        .buttonStyle(.bordered)
                }
            }
            Text("\(entry.kind.displayName)\(entry.description.map { " · \($0)" } ?? "")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error = installErrors[entry.id] {
                Text("安装失败：\(error)")
                    .font(.caption)
                    .foregroundStyle(Palette.rose)
            }
        }
        .padding(.vertical, 2)
    }

    private func isInstalled(_ entry: IDuanJuSubscriptionEntry) -> Bool {
        pluginManager.plugins.contains { $0.id == entry.id || $0.manifest.name == entry.name }
    }

    @MainActor
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        guard await SmartPaste.reachable(subscriptionURL) else {
            loadError = "连不上订阅地址，请检查网络后再试。"
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: subscriptionURL)
            let document = try IDuanJuImporter.parse(data)
            entries = document.plugins
            documentName = document.name
        } catch {
            loadError = error.localizedDescription
        }
    }

    @MainActor
    private func install(_ entry: IDuanJuSubscriptionEntry) async {
        installingIds.insert(entry.id)
        defer { installingIds.remove(entry.id) }
        do {
            _ = try await IDuanJuImporter.install(entry: entry, base: base, pluginManager: pluginManager)
            installErrors.removeValue(forKey: entry.id)
        } catch {
            installErrors[entry.id] = error.localizedDescription
        }
    }
}

// MARK: - Message haptics (iOS 17+ only)
//
// `sensoryFeedback(_:trigger:)` needs iOS 17, but the app still runs on
// iOS 16.2, so the feedback is applied through this modifier, which
// does nothing on older systems.
private struct MessageHapticsModifier: ViewModifier {
    var isError: Bool
    var trigger: String?

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.sensoryFeedback(isError ? .error : .success, trigger: trigger)
        } else {
            content
        }
    }
}
