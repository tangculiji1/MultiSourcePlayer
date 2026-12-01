// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Search across all enabled plugins
//
// 映匣's global search: one field, a live per-source progress strip,
// then the hits as a poster wall instead of a plain list.

struct SearchView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var tvBoxManager: TVBoxManager
    @StateObject private var searchService = SearchService()

    @State private var query = ""
    @State private var selected: MediaItem?

    /// Local matches from the built-in public-domain library.
    private var builtinResults: [MediaItem] {
        PublicDomainLibrary.search(query)
    }

    private var hasAnything: Bool {
        !builtinResults.isEmpty || !searchService.results.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    if searchService.isSearching || !searchService.perSourceProgress.isEmpty {
                        progressPanel
                    }

                    if !builtinResults.isEmpty {
                        shelf(title: "内置片库", items: builtinResults)
                    }

                    if !searchService.results.isEmpty {
                        shelf(title: "全部结果", items: searchService.results.map(\.item))
                    }

                    if !searchService.failedPlugins.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(searchService.failedPlugins.keys.sorted()), id: \.self) { pluginId in
                                Text("插件 \(pluginId) 搜索失败：\(searchService.failedPlugins[pluginId] ?? "")")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Palette.rose)
                            }
                        }
                        .padding(.horizontal, DSLayout.gutter)
                    }

                    if !query.isEmpty, !hasAnything, !searchService.isSearching {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "没有找到相关内容",
                            message: "换个关键词试试，或者在「我的 → 插件管理」里多装几个源。"
                        )
                        .padding(.top, 20)
                    }

                    if query.isEmpty {
                        InfoCardView(
                            icon: "text.magnifyingglass",
                            title: "跨源搜索",
                            message: "输入关键词后，会同时查询内置公有领域片库和所有已启用的插件。各源进度与失败互不影响。"
                        )
                    }
                }
                .padding(.vertical, 16)
            }
            .background { ScreenBackdrop() }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索短剧、视频、漫画、小说")
            .onSubmit(of: .search) {
                Task { await searchService.search(query: query) }
            }
            .onChange(of: query) { _, newValue in
                if newValue.isEmpty { searchService.clear() }
            }
            .task {
                searchService.bind(to: pluginManager, tvBoxManager: tvBoxManager)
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

    // MARK: - Pieces

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在搜索 \(searchService.perSourceProgress.count) 个源")
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                if searchService.isSearching {
                    Button("取消") { searchService.cancel() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.cyan)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(searchService.perSourceProgress.keys.sorted()), id: \.self) { pluginId in
                        if let progress = searchService.perSourceProgress[pluginId] {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(color(for: progress.state))
                                    .frame(width: 6, height: 6)
                                Text("\(displayName(for: pluginId)) \(stateText(progress.state)) · \(progress.resultCount)")
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(.primary.opacity(0.7))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background {
                                Capsule()
                                    .fill(.ultraThinMaterial)
                                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.6))
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassPanel()
        .padding(.horizontal, DSLayout.gutter)
    }

    private func shelf(title: String, items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Text("\(items.count) 条")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
            }
            .padding(.horizontal, DSLayout.gutter)

            LazyVGrid(columns: DSLayout.posterColumns, spacing: DSLayout.gridRowSpacing) {
                ForEach(items) { item in
                    Button { selected = item } label: {
                        PosterCardView(item: item, width: 110, height: 156)
                    }
                    .buttonStyle(LiftButtonStyle())
                }
            }
            .padding(.horizontal, DSLayout.gutter)
        }
    }

    /// Search progress keys are plugin ids or `tvbox:<configId>`; show a
    /// human name for both instead of the raw key.
    private func displayName(for sourceId: String) -> String {
        if sourceId.hasPrefix("tvbox:") {
            let configId = String(sourceId.dropFirst("tvbox:".count))
            return tvBoxManager.configs.first(where: { $0.id == configId })?.name ?? "TVBox"
        }
        return pluginManager.plugins.first(where: { $0.id == sourceId })?.manifest.name ?? sourceId
    }

    private func color(for state: SearchSourceState) -> Color {
        switch state {
        case .pending: return Palette.amber
        case .searching: return Palette.cyan
        case .done: return Palette.teal
        case .failed: return Palette.rose
        }
    }

    private func stateText(_ state: SearchSourceState) -> String {
        switch state {
        case .pending: return "等待"
        case .searching: return "搜索中"
        case .done: return "完成"
        case .failed: return "失败"
        }
    }
}
