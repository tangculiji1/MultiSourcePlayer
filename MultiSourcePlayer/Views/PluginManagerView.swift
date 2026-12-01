// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Plugin manager UI

/// Install, enable/disable and remove plugins. Installing from a file
/// uses the document picker; installing from a URL downloads the `.js`
/// once over https. The sample plugin is listed like any other plugin
/// and can be removed.
struct PluginManagerView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @Environment(\.dismiss) private var dismiss

    @State private var showingImporter = false
    @State private var showingURLInstall = false
    @State private var showingSubscriptionSheet = false
    @State private var showingM3UImporter = false
    @State private var showingIDuanJuSheet = false
    @State private var iduanjuText = ""
    @State private var subscriptionText = ""
    @State private var urlString = ""
    @State private var manifestText = ""
    @State private var message: String?
    @State private var isInstalling = false

    var body: some View {
        NavigationStack {
            List {
                Section("当前引擎") {
                    Text(pluginManager.engineName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if !PluginRuntimeFactory.usesQuickJS {
                        Text("当前使用 JavaScriptCore 备用运行时。按 README 接入 QuickJS SPM 包后，这里会显示 QuickJS。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                            }
                        }
                    }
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
                    Text("插件必须尊重版权和各网站的使用条款。本应用不自带任何真实内容源，只内置一个公有领域示例插件。安装来路不明的插件有风险：插件只能在沙箱里运行，但仍请只安装你信任的来源。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let message {
                    Section { Text(message).font(.subheadline) }
                }
            }
            .scrollContentBackground(.hidden)
            .background { ScreenBackdrop() }
            .navigationTitle("插件管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("添加") {
                        Button("从文件安装") { showingImporter = true }
                        Button("从 URL 安装") { showingURLInstall = true }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [UTType(filenameExtension: "js") ?? .plainText, UTType.json],
                allowsMultipleSelection: false
            ) { result in
                Task { await installFromFile(result) }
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
                                if importSubscription() {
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
                                Task { await importIDuanJuSubscription() }
                            }
                            .disabled(isInstalling || iduanjuText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .alert("从 URL 安装插件", isPresented: $showingURLInstall) {
                TextField("https://…/main.js", text: $urlString)
                    .textInputAutocapitalization(.never)
                TextField("插件 ID（manifest 中的 id）", text: $manifestText)
                    .textInputAutocapitalization(.never)
                Button("取消", role: .cancel) {}
                Button("安装") {
                    Task { await installFromURL() }
                }
            } message: {
                Text("只支持 https 链接。安装时需要同时提供该插件的 manifest（id、名称、版本等），见 Plugins/Examples/sample-manifest.json 的格式。")
            }
        }
    }

    // MARK: - Subscription / M3U import

    /// Import an i短剧 subscription: either a URL ending in
    /// `subscription.json` (packages are then downloaded) or the pasted
    /// document itself (packages must use absolute URLs).
    @MainActor
    private func importIDuanJuSubscription() async {
        let input = iduanjuText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isInstalling else { return }
        isInstalling = true
        defer { isInstalling = false }
        do {
            var entries: [IDuanJuSubscriptionEntry] = []
            var base: URL?
            if let url = URL(string: input), let scheme = url.scheme, scheme.lowercased().hasPrefix("http") {
                let (data, _) = try await URLSession.shared.data(from: url)
                let document = try IDuanJuImporter.parse(data)
                entries = document.plugins
                base = url.deletingLastPathComponent()
            } else {
                guard let data = input.data(using: .utf8) else {
                    message = "订阅内容不是文本。"
                    return
                }
                let document = try IDuanJuImporter.parse(data)
                entries = document.plugins
                base = nil
            }

            var installed: [String] = []
            var failures: [String] = []
            for entry in entries {
                do {
                    let plugin = try await IDuanJuImporter.install(
                        entry: entry,
                        base: base,
                        pluginManager: pluginManager
                    )
                    installed.append(plugin.manifest.name)
                } catch {
                    failures.append("\(entry.name)：\(error.localizedDescription)")
                }
            }

            if installed.isEmpty {
                message = "i短剧 订阅没有装上任何插件。\n" + failures.prefix(4).joined(separator: "\n")
            } else {
                message = "已安装 \(installed.count) 个 i短剧 插件（\(installed.joined(separator: "、"))）"
                if !failures.isEmpty {
                    message = (message ?? "") + "\n失败 \(failures.count) 个：" + failures.prefix(4).joined(separator: "\n")
                }
                iduanjuText = ""
                showingIDuanJuSheet = false
            }
        } catch {
            message = "i短剧 订阅导入失败：\(error.localizedDescription)"
        }
    }

    /// Validate a pasted subscription JSON. Only the manifests are
    /// verified and listed — nothing is installed, because a
    /// subscription carries no plugin source. Returns true on success
    /// (the sheet closes only then, so an error stays visible).
    private func importSubscription() -> Bool {
        do {
            let manifests = try PluginSubscription.importFromPaste(subscriptionText)
            let names = manifests.map(\.name).joined(separator: "、")
            message = "已验证 \(manifests.count) 个插件清单（\(names)），需另行安装 .js 源码。"
            subscriptionText = ""
            return true
        } catch {
            message = "订阅导入失败：\(error.localizedDescription)"
            return false
        }
    }

    private func importM3U(_ result: Result<[URL], Error>) async {
        do {
            let urls = try result.get()
            guard let m3uURL = urls.first else { return }
            guard m3uURL.startAccessingSecurityScopedResource() else {
                message = "无法读取选择的文件。"
                return
            }
            defer { m3uURL.stopAccessingSecurityScopedResource() }
            let data = try Data(contentsOf: m3uURL)
            let channels = M3UParser.parse(data: data)
            try M3UChannelStore.save(channels)
            message = "已导入 \(channels.count) 个直播频道（在「直播」Tab 查看）"
        } catch {
            message = "M3U 导入失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Install flows

    private func installFromFile(_ result: Result<[URL], Error>) async {
        do {
            let urls = try result.get()
            guard let jsURL = urls.first else { return }
            guard jsURL.startAccessingSecurityScopedResource() else {
                message = "无法读取选择的文件。"
                return
            }
            defer { jsURL.stopAccessingSecurityScopedResource() }
            let source = try String(contentsOf: jsURL, encoding: .utf8)
            // The manifest is expected next to the .js file with the same
            // base name, e.g. `my-plugin.js` + `my-plugin.json`.
            let manifestURL = jsURL.deletingPathExtension().appendingPathExtension("json")
            let manifestData = try Data(contentsOf: manifestURL)
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: manifestData)
            let installed = try pluginManager.install(source: source, manifest: manifest)
            message = "已安装插件：\(installed.manifest.name)"
        } catch {
            message = "安装失败：\(error.localizedDescription)"
        }
    }

    private func installFromURL() async {
        isInstalling = true
        defer { isInstalling = false }
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            message = "URL 无效。"
            return
        }
        // URL installs need a manifest. For now the manifest is built
        // from the id the user typed; authors should ship a manifest
        // JSON next to their .js file — see README "Writing a plugin".
        let manifest = PluginManifest(
            id: manifestText.isEmpty ? url.deletingPathExtension().lastPathComponent : manifestText,
            name: manifestText.isEmpty ? url.deletingPathExtension().lastPathComponent : manifestText,
            version: "0.1.0",
            author: "unknown",
            description: "从 URL 安装的插件（请在 manifest 中补充完整信息）。",
            kinds: [.video]
        )
        do {
            let installed = try await pluginManager.install(fromRemoteJS: url, manifest: manifest)
            message = "已安装插件：\(installed.manifest.name)"
        } catch {
            message = "安装失败：\(error.localizedDescription)"
        }
    }
}
