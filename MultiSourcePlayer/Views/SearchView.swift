// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Search across all enabled plugins

struct SearchView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @StateObject private var searchService = SearchService()

    @State private var query = ""
    @State private var selected: MediaItem?

    /// Local matches from the built-in public-domain library.
    private var builtinResults: [MediaItem] {
        PublicDomainLibrary.search(query)
    }

    var body: some View {
        NavigationStack {
            List {
                if searchService.isSearching {
                    HStack {
                        ProgressView()
                        Button("取消") { searchService.cancel() }
                    }
                }
                if !searchService.perSourceProgress.isEmpty {
                    Section("各源进度") {
                        ForEach(Array(searchService.perSourceProgress.keys.sorted()), id: \.self) { pluginId in
                            if let progress = searchService.perSourceProgress[pluginId] {
                                HStack {
                                    Text(pluginId)
                                    Spacer()
                                    Text("\(stateText(progress.state)) · \(progress.resultCount) 条")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !builtinResults.isEmpty {
                    Section("公有领域片库") {
                        ForEach(builtinResults) { item in
                            Button { selected = item } label: {
                                MediaRow(item: item)
                            }
                        }
                    }
                }
                ForEach(searchService.results) { result in
                    Button { selected = result.item } label: {
                        HStack {
                            MediaRow(item: result.item)
                            Spacer()
                            if searchService.reachable[result.id] == true {
                                Text("可播放")
                                    .font(.caption)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.green.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
                ForEach(Array(searchService.failedPlugins.keys.sorted()), id: \.self) { pluginId in
                    Text("插件 \(pluginId) 搜索失败：\(searchService.failedPlugins[pluginId] ?? "")")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if !query.isEmpty, searchService.results.isEmpty, builtinResults.isEmpty, !searchService.isSearching {
                    Text("没有找到相关内容")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, prompt: "搜索短剧、视频、漫画")
            .onSubmit(of: .search) {
                Task { await searchService.search(query: query) }
            }
            .onChange(of: query) { _, newValue in
                if newValue.isEmpty { searchService.clear() }
            }
            .task {
                searchService.bind(to: pluginManager)
            }
            .navigationDestination(item: $selected) { item in
                switch item.kind {
                case .video, .shortDrama:
                    VideoDetailView(item: item)
                case .manga:
                    MangaDetailView(item: item)
                case .live:
                    LiveDetailView(item: item)
                case .novel:
                    NovelDetailPlaceholderView(item: item)
                }
            }
        }
    }

    private func stateText(_ state: SearchSourceState) -> String {
        switch state {
        case .pending: return "等待中"
        case .searching: return "搜索中"
        case .done: return "完成"
        case .failed(let message): return "失败：\(message)"
        }
    }
}
