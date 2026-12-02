// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Switch source by title

/// 换源面板：按标题在所有已启用的源里重新找这部片子。
///
/// 跨源的条目 id 互不通用（TVBox 的 vod_id、插件的 id 各说各话），
/// 所以这里不做 "拿同一个 id 去问别人"，而是用标题搜索：
///  - 已启用的插件源：`pluginManager.search(title)`，取标题最接近的命中；
///  - 已启用的 TVBox 站点：`TVBoxCMSClient.search`。
/// 命中后把该源的条目交回调用方，由它 push 新的详情页——这样集数、
/// 线路、封面都来自新源自己，不会再出现 "换了源还是旧数据"。
struct SourceSwitchSheet: View {
    var item: MediaItem
    var onPick: (MediaItem) -> Void

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var tvBoxManager: TVBoxManager
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [SourceRow] = []
    @State private var isLoading = true
    @State private var message: String?

    private struct SourceRow: Identifiable {
        var id: String { sourceName + "#" + hit.id }
        var sourceName: String
        var hit: MediaItem
        var episodeCount: Int?
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("按标题在其它源里重新搜索")
                            .font(.system(size: 14, weight: .semibold))
                        Text("「\(item.title)」")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在逐个源搜索…").foregroundStyle(.secondary)
                        }
                    }
                } else if rows.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("其它源里没有找到同名内容").font(.system(size: 14, weight: .semibold))
                            Text(message ?? "可以在「源管理」里多导入几个源，或换个更短的标题再搜一次。")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Section("命中的源") {
                        ForEach(rows) { row in
                            Button {
                                onPick(row.hit)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(row.sourceName)
                                            .font(.system(size: 15, weight: .semibold))
                                        Text(row.hit.title)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                        Text(subtitle(for: row))
                                            .font(.system(size: 12, weight: .medium, design: .rounded))
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.triangle.swap")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Palette.accent)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { ScreenBackdrop() }
            .navigationTitle("换源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func subtitle(for row: SourceRow) -> String {
        var parts: [String] = []
        if let count = row.episodeCount, count > 0 { parts.append("\(count) 集") }
        parts.append(row.hit.pluginId.hasPrefix("tvbox:") ? "TVBox 站点" : "插件源")
        return parts.joined(separator: " · ")
    }

    // MARK: - Load

    @MainActor
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let query = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            message = "标题为空，无法搜索。"
            return
        }

        var found: [SourceRow] = []

        // 1) Plugin sources, one by one (keeps everything on the main actor
        //    and avoids hammering the JS runtime with parallel calls).
        for plugin in pluginManager.enabledPlugins where plugin.id != item.pluginId {
            let hits = (try? await pluginManager.search(query, on: plugin)) ?? []
            guard let hit = Self.bestMatch(in: hits.map(\.item), query: query) else { continue }
            let episodes = (try? await pluginManager.episodes(id: hit.id, on: plugin)) ?? []
            found.append(SourceRow(
                sourceName: plugin.manifest.name,
                hit: hit,
                episodeCount: episodes.isEmpty ? hit.episodeCount : episodes.count
            ))
        }

        // 2) TVBox / MacCMS sites. JS sites are searched through their
        // spider runtime (same TVBox vod shape back).
        for config in tvBoxManager.configs where config.isEnabled && config.kind == .cms {
            let site = TVBoxSite(name: config.name, api: config.apiURL, searchable: true, ext: config.ext)
            let hits = await TVBoxCMSClient.search(site: site, query: query, configId: config.id)
            guard let hit = Self.bestMatch(in: hits, query: query) else { continue }
            found.append(SourceRow(
                sourceName: config.name,
                hit: hit,
                episodeCount: hit.episodeCount
            ))
        }
        for config in tvBoxManager.configs where config.isEnabled && config.kind == .js {
            let hits = await TVBoxSpiderClient.shared.search(config: config, query: query)
            guard let hit = Self.bestMatch(in: hits, query: query) else { continue }
            found.append(SourceRow(
                sourceName: config.name,
                hit: hit,
                episodeCount: hit.episodeCount
            ))
        }

        rows = found.sorted { ($0.episodeCount ?? 0) > ($1.episodeCount ?? 0) }
    }

    /// Prefer an exact / prefix title match, otherwise the first hit —
    /// search engines already rank by relevance.
    private static func bestMatch(in items: [MediaItem], query: String) -> MediaItem? {
        let normalized = query.replacingOccurrences(of: " ", with: "").lowercased()
        if let exact = items.first(where: { $0.title.replacingOccurrences(of: " ", with: "").lowercased() == normalized }) {
            return exact
        }
        if let prefix = items.first(where: { $0.title.replacingOccurrences(of: " ", with: "").lowercased().hasPrefix(normalized) }) {
            return prefix
        }
        return items.first
    }
}
