// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Unified source list
//
// Three ways to get TVBox sources in: paste a whole config (or just the
// share text), pull a subscription link, or pick a .json/.txt file.
// Each `sites` entry of type 0/1 becomes one MacCMS source, so a single
// shared config usually lands 20+ sites at once.
//
// "从剪贴板粘贴" is the front door: it reads the clipboard once (only
// on tap — never on appear) and `SmartPaste` routes the content — a
// TVBox config or a subscription link imports here, anything else gets
// a pointer to the right page instead of a cryptic error. Links and
// files both accept batches (one URL per line / multiple files).

struct SourcesView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var tvBoxManager: TVBoxManager
    @EnvironmentObject private var sourceManager: SourceManager

    @State private var showingPaste = false
    @State private var showingLink = false
    @State private var showingImporter = false
    @State private var pasteText = ""
    @State private var linkText = ""
    @State private var isWorking = false
    @State private var isTesting = false
    @State private var isUpdating = false
    @State private var message: String?
    @State private var messageIsError = false

    var body: some View {
        NavigationStack {
            List {
                importSection
                tvBoxSection
                pluginSection
                toolsSection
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
            .sensoryFeedback(messageIsError ? .error : .success, trigger: message)
            .navigationTitle("来源管理")
            .task {
                sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
            }
            .sheet(isPresented: $showingPaste) { pasteSheet }
            .sheet(isPresented: $showingLink) { linkSheet }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json, .plainText, .text],
                allowsMultipleSelection: true
            ) { result in
                handleFiles(result)
            }
        }
    }

    // MARK: - Import

    private var importSection: some View {
        Section {
            Button {
                Task { await smartPaste() }
            } label: {
                Label("从剪贴板粘贴（自动识别）", systemImage: "doc.on.clipboard")
            }
            Button {
                pasteText = ""
                showingPaste = true
            } label: {
                Label("粘贴 TVBox 配置 / 分享文本", systemImage: "doc.on.clipboard.fill")
            }
            Button {
                linkText = ""
                showingLink = true
            } label: {
                Label("从订阅链接导入（可批量）", systemImage: "link")
            }
            Button {
                showingImporter = true
            } label: {
                Label("从文件导入（.json / .txt，可多选）", systemImage: "folder")
            }
            if isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在导入…").font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("导入源")
        } footer: {
            Text("支持整份 TVBox 配置（sites 数组）、只含 url 的简表、base64 分享文本，或单个 MacCMS 接口地址。只取 type 为 0 / 1 的影视站点，重复的接口会自动跳过。链接支持一次粘贴多行，每行一个地址。")
        }
    }

    private var pasteSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("把 TVBox 配置 JSON、分享文本（可能是一长串 base64）或一个接口地址贴进来。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                TextEditor(text: $pasteText)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .scrollContentBackground(.hidden)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Palette.hairline, lineWidth: 0.6)
                            )
                    }
                    .padding(.horizontal, 16)
            }
            .padding(.vertical, 12)
            .background { ScreenBackdrop() }
            .navigationTitle("粘贴导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showingPaste = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 16) {
                        Button("粘贴") {
                            if let text = SmartPaste.clipboardText() { pasteText = text }
                        }
                        Button("导入") {
                            showingPaste = false
                            importText(pasteText)
                        }
                        .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private var linkSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("每行一个订阅链接或 MacCMS 接口地址，会依次导入。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                TextEditor(text: $linkText)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .scrollContentBackground(.hidden)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Palette.hairline, lineWidth: 0.6)
                            )
                    }
                    .padding(.horizontal, 16)
            }
            .padding(.vertical, 12)
            .background { ScreenBackdrop() }
            .navigationTitle("从链接导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showingLink = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入") {
                        let text = linkText
                        showingLink = false
                        importLinks(text)
                    }
                    .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Sections

    private var tvBoxSection: some View {
        Section {
            if tvBoxManager.configs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("还没有视频源", systemImage: "tray")
                        .font(.headline)
                    Text("复制一份 TVBox 配置或订阅链接，点下面的按钮，应用会自动识别并导入；也可以粘贴配置文本或从文件导入。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("从剪贴板粘贴") { Task { await smartPaste() } }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Palette.accent, in: Capsule())
                }
                .padding(.vertical, 4)
            }
            ForEach(tvBoxManager.configs) { config in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(config.name).font(.headline)
                        Text(config.apiURL.absoluteString)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("延迟 \(latencyText(config.lastLatencyMs))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(
                        get: { config.isEnabled },
                        set: { value in
                            tvBoxManager.setEnabled(config, enabled: value)
                            sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
                        }
                    ))
                    .labelsHidden()
                }
                .padding(.vertical, 2)
            }
            .onDelete { indexSet in
                for index in indexSet {
                    guard tvBoxManager.configs.indices.contains(index) else { continue }
                    tvBoxManager.remove(tvBoxManager.configs[index])
                }
                sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
                message = "已删除选中的源。"
                messageIsError = false
            }
        } header: {
            Text("TVBox 源（\(tvBoxManager.configs.count)）")
        } footer: {
            Text("左滑可以删除单个源。导入的站点会在「视频」页的 TVBox 最新、以及全局搜索里出现。")
        }
    }

    private var pluginSources: [ManagedSource] {
        sourceManager.sources.filter { $0.kind == .plugin }
    }

    private var pluginSection: some View {
        Section {
            if pluginSources.isEmpty {
                Text("没有已安装的插件。去「我的 → 插件管理」安装插件后，插件源会出现在这里。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(pluginSources) { source in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name).font(.headline)
                        Text("插件 · 延迟 \(latencyText(source.latencyMs))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { source.isEnabled },
                        set: { enabled in
                            sourceManager.setEnabled(
                                source,
                                enabled: enabled,
                                pluginManager: pluginManager,
                                tvBoxManager: tvBoxManager
                            )
                        }
                    ))
                    .labelsHidden()
                }
            }
        } header: {
            Text("插件源")
        }
    }

    private var toolsSection: some View {
        Section {
            Button("测速全部源") {
                Task {
                    isTesting = true
                    await sourceManager.speedTestAll(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
                    isTesting = false
                }
            }
            .disabled(isTesting || isUpdating)
            Button("重新加载并测速") {
                Task {
                    isUpdating = true
                    await sourceManager.updateAll(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
                    isUpdating = false
                }
            }
            .disabled(isTesting || isUpdating)
            if isTesting || isUpdating {
                ProgressView()
            }
        } footer: {
            Text("测速只发一次 HEAD 请求，不会向任何站点拉取内容。")
        }
    }

    // MARK: - Smart paste

    /// Read the clipboard once (only ever called from a tap) and route
    /// its content: a TVBox config or link imports here, anything else
    /// gets a pointer to the right page.
    @MainActor
    private func smartPaste() async {
        guard let text = SmartPaste.clipboardText(), !text.isEmpty else {
            message = "剪贴板是空的。先复制一份 TVBox 配置或订阅链接。"
            messageIsError = true
            return
        }
        switch SmartPaste.detect(text) {
        case .tvBoxConfig:
            importText(text)
        case .jsonURL(let url), .httpURL(let url):
            importLink(url.absoluteString)
        case .pluginJSURL:
            message = "这是插件链接，请到「我的 → 插件管理」里安装。"
            messageIsError = false
        case .iduanjuSubscriptionURL, .subscriptionJSON:
            message = "这是插件订阅，请到「我的 → 插件管理」里导入。"
            messageIsError = false
        case .m3uURL, .m3uText:
            message = "这是 M3U 直播列表，请到「我的 → 插件管理」里导入。"
            messageIsError = false
        case .unknown:
            message = "剪贴板里没有可识别的 TVBox 配置或订阅链接。"
            messageIsError = true
        }
    }

    // MARK: - Actions

    private func latencyText(_ ms: Double?) -> String {
        guard let ms else { return "—" }
        return String(format: "%.0f ms", ms)
    }

    private func importText(_ text: String) {
        isWorking = true
        defer { isWorking = false }
        do {
            let added = try tvBoxManager.importSites(text: text)
            sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
            message = added > 0 ? "已导入 \(added) 个源。" : "这些源都已经存在，没有新增。"
            messageIsError = false
        } catch {
            message = "导入失败：\(error.localizedDescription)"
            messageIsError = true
        }
    }

    private func importLink(_ raw: String) {
        guard let url = TVBoxConfigParser.normalizedURL(raw),
              TVBoxConfigParser.isHTTP(url) else {
            message = "链接无效，请输入 http(s) 地址。"
            messageIsError = true
            return
        }
        isWorking = true
        Task { @MainActor in
            do {
                let added = try await tvBoxManager.importSites(from: url)
                sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
                message = added > 0 ? "已导入 \(added) 个源。" : "这份配置里的源都已经存在。"
                messageIsError = false
            } catch {
                message = "导入失败：\(error.localizedDescription)"
                messageIsError = true
            }
            isWorking = false
        }
    }

    /// Batch link import: one URL per line, imported in order, with a
    /// single summary at the end instead of one message per link.
    private func importLinks(_ raw: String) {
        let lines = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        isWorking = true
        Task { @MainActor in
            var addedTotal = 0
            var failures: [String] = []
            for line in lines {
                guard let url = TVBoxConfigParser.normalizedURL(line),
                      TVBoxConfigParser.isHTTP(url) else {
                    failures.append("\(line)：不是有效的 http(s) 地址")
                    continue
                }
                do {
                    addedTotal += try await tvBoxManager.importSites(from: url)
                } catch {
                    failures.append("\(url.host ?? line)：\(error.localizedDescription)")
                }
            }
            sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
            var summary = addedTotal > 0 ? "已导入 \(addedTotal) 个源。" : "没有新增源（都已存在）。"
            if !failures.isEmpty {
                summary += "\n失败 \(failures.count) 个：" + failures.prefix(4).joined(separator: "\n")
            }
            message = summary
            messageIsError = addedTotal == 0 && !failures.isEmpty
            isWorking = false
        }
    }

    /// Batch file import: every picked file is read as config text and
    /// imported, with one summary at the end.
    private func handleFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            message = "读取文件失败：\(error.localizedDescription)"
            messageIsError = true
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isWorking = true
            var addedTotal = 0
            var failures: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url),
                      let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                    failures.append("\(url.lastPathComponent)：文件不是文本")
                    continue
                }
                do {
                    addedTotal += try tvBoxManager.importSites(text: text)
                } catch {
                    failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
            var summary = addedTotal > 0 ? "已导入 \(addedTotal) 个源。" : "没有新增源（都已存在）。"
            if !failures.isEmpty {
                summary += "\n失败 \(failures.count) 个：" + failures.prefix(4).joined(separator: "\n")
            }
            message = summary
            messageIsError = addedTotal == 0 && !failures.isEmpty
            isWorking = false
        }
    }
}
