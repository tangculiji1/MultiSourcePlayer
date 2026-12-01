// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Unified source list

/// Lists every source — installed plugins plus TVBox configs — with
/// an enable toggle, last measured latency, a speed test, and an
/// update action. A form adds a custom CMS (or other TVBox-kind)
/// source through `TVBoxManager`.
///
/// Wiring (done by the app's ContentView): `PluginManager`,
/// `TVBoxManager` and `SourceManager` are provided as environment
/// objects.
struct SourcesView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var tvBoxManager: TVBoxManager
    @EnvironmentObject private var sourceManager: SourceManager

    @State private var showingAddCMS = false
    @State private var newName = ""
    @State private var newURLString = ""
    @State private var newKind: TVBoxSourceKind = .cms
    @State private var isTesting = false
    @State private var isUpdating = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section("全部来源") {
                    if sourceManager.sources.isEmpty {
                        Text("没有可用来源。安装一个插件，或添加一个自定义 CMS。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sourceManager.sources) { source in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name).font(.headline)
                                Text("\(source.kind.displayName) · 延迟 \(latencyText(source.latencyMs))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { source.isEnabled },
                                set: { sourceManager.setEnabled(source, enabled: $0, pluginManager: pluginManager, tvBoxManager: tvBoxManager) }
                            ))
                            .labelsHidden()
                        }
                    }
                }

                Section {
                    Button("测速") {
                        Task {
                            isTesting = true
                            await sourceManager.speedTestAll(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
                            isTesting = false
                        }
                    }
                    .disabled(isTesting || isUpdating)
                    Button("更新") {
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
                    Text("测速对插件首页和 TVBox 接口各发一次 HEAD 请求；更新会重新读取本地插件清单并重新测速，不会从网上拉取任何订阅。")
                }

                if let message {
                    Section { Text(message).font(.subheadline) }
                }
            }
            .scrollContentBackground(.hidden)
            .background { ScreenBackdrop() }
            .navigationTitle("来源管理")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("添加 CMS") { showingAddCMS = true }
                }
            }
            .task {
                sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
            }
            .sheet(isPresented: $showingAddCMS) {
                NavigationStack {
                    Form {
                        Section("自定义 CMS") {
                            TextField("名称", text: $newName)
                            TextField("https://…/api.php/provide/vod/", text: $newURLString)
                                .textInputAutocapitalization(.never)
                                .keyboardType(.URL)
                            Picker("类型", selection: $newKind) {
                                ForEach(TVBoxSourceKind.allCases, id: \.self) { kind in
                                    Text(kind.displayName).tag(kind)
                                }
                            }
                        }
                        if newKind == .python {
                            Section {
                                Text("Python 类型仅作记录，应用不会执行 Python 源。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .navigationTitle("添加自定义 CMS")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showingAddCMS = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("保存") { addCustomCMS() }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func latencyText(_ ms: Double?) -> String {
        guard let ms else { return "—" }
        return String(format: "%.0f ms", ms)
    }

    private func addCustomCMS() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = newURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            message = "请填写名称。"
            return
        }
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            message = "接口地址无效，请输入 http(s) 链接。"
            return
        }
        let config = TVBoxConfig(name: name, kind: newKind, apiURL: url)
        tvBoxManager.add(config)
        sourceManager.refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
        message = "已添加来源：\(name)"
        newName = ""
        newURLString = ""
        newKind = .cms
        showingAddCMS = false
    }
}
