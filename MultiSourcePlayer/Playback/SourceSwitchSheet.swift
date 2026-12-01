// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Switch source, resume from current position

/// Lists other enabled plugins that serve the same content kind and,
/// for each, loads episodes for the same title id (best-effort: ids
/// are plugin-scoped, so another source may not have this title).
/// Tapping a source calls `onSelect(plugin, firstEpisode)` and the
/// caller resumes playback from `currentPosition`.
///
/// 切换源后从当前位置继续播放：选源后播放器用新源的第一集（或调用方
/// 选定的集）从当前位置继续播放，而不是从头开始。
struct SourceSwitchSheet: View {
    var item: MediaItem
    var currentPosition: TimeInterval
    var onSelect: (InstalledPlugin, Episode) -> Void

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [SourceRow] = []
    @State private var isLoading = true

    private struct SourceRow: Identifiable {
        var id: String { plugin.id }
        var plugin: InstalledPlugin
        var episodes: [Episode]
    }

    private var otherPlugins: [InstalledPlugin] {
        pluginManager.enabledPlugins.filter {
            $0.id != item.pluginId && $0.manifest.kinds.contains(item.kind)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("切换源后从当前位置继续播放（\(format(currentPosition))）。只列出已启用且提供「\(item.kind.displayName)」的其它源；同一标题在不同源的编号可能不同，能找到即列出。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if isLoading {
                    ProgressView("正在查询其它源…")
                } else if rows.isEmpty {
                    Text("没有其它可用源")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(rows) { row in
                        Button {
                            guard let first = row.episodes.sorted(by: { $0.index < $1.index }).first else { return }
                            onSelect(row.plugin, first)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.plugin.manifest.name)
                                        .font(.headline)
                                    if row.episodes.isEmpty {
                                        Text("该源无此内容")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("\(row.episodes.count) 集 · 从 \(format(currentPosition)) 继续")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if !row.episodes.isEmpty {
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .disabled(row.episodes.isEmpty)
                    }
                }
            }
            .navigationTitle("切换源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        var loaded: [SourceRow] = []
        for plugin in otherPlugins {
            let episodes = (try? await pluginManager.episodes(id: item.id, on: plugin)) ?? []
            loaded.append(SourceRow(plugin: plugin, episodes: episodes))
        }
        rows = loaded
    }

    private func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
