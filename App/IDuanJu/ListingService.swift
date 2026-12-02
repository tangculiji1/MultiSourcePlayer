// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// Extracted from MultiSourcePlayer/Services/SearchService.swift (ListingService only).
// SearchService itself (cross-plugin search + PinyinSearch ranking) is NOT grafted;
// yingxiaios has its own global search (GlobalSearchView).

import Foundation

// MARK: - Aggregated listing

/// Loads one category page from every enabled plugin that serves the
/// requested kind, for the browse grids.
@MainActor
final class ListingService: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    private var pluginManager: PluginManager?

    init(pluginManager: PluginManager? = nil) {
        self.pluginManager = pluginManager
    }

    /// Bind to the app's shared PluginManager (views create the service
    /// before the environment is available, so this is done in `.task`).
    func bind(to manager: PluginManager) {
        pluginManager = manager
    }

    func load(kind: ContentKind, category: String = "all", page: Int = 1) async {
        guard let pluginManager else { return }
        isLoading = true
        defer { isLoading = false }
        let plugins = pluginManager.enabledPlugins.filter { $0.manifest.kinds.contains(kind) }
        let loaded = await withTaskGroup(of: [MediaItem].self) { group in
            for plugin in plugins {
                group.addTask {
                    // Unwrapped local `pluginManager` (see search above).
                    (try? await pluginManager.list(category: category, page: page, on: plugin)) ?? []
                }
            }
            var all: [MediaItem] = []
            for await batch in group { all.append(contentsOf: batch) }
            return all
        }
        var seen = Set<String>()
        items = loaded.filter { seen.insert($0.pluginId + "/" + $0.id).inserted }
        lastError = plugins.isEmpty ? nil : (items.isEmpty ? "这些源没有返回内容，可能是插件需要登录或暂时不可用。" : nil)
    }
}
