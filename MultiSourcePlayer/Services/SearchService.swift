// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Per-source search progress

/// The state of one plugin during a search.
enum SearchSourceState {
    case pending
    case searching
    case done
    case failed(String)
}

/// One plugin's progress during a search, keyed by plugin id in
/// `SearchService.perSourceProgress`.
struct SearchSourceProgress {
    var pluginId: String
    var state: SearchSourceState
    var resultCount: Int
}

// MARK: - Search service

/// Runs one query across every enabled plugin and merges the results.
///
///  - Plugins are called concurrently with a task group; a slow or
///    failing plugin never blocks the others, and its error is reported
///    per plugin instead of failing the whole search.
///  - Duplicate titles from different plugins are kept as separate
///    results (they may be different editions), but the same
///    `pluginId + id` pair is de-duplicated.
///  - Results are sorted by score, then by title, so the order is stable.
///
/// Progress is published per plugin (`perSourceProgress`), the search
/// can be cancelled (`cancel()`), and after merging the first 20
/// results get a lightweight reachability check: a 3 s HEAD on each
/// cover URL, recorded in `reachable` and used to sort accessible
/// results first. Checking play URLs would need an episode fetch per
/// result and is deliberately not done here.
///
/// Ranking re-uses `PinyinSearch` (YingXia-style): each merged result
/// is re-scored against the query by exact / prefix / pinyin /
/// initials / fuzzy match, and that score orders results within each
/// reachability group. Results are never filtered out by this step —
/// a plugin may legitimately match on author or tags — the pinyin
/// score only ranks.
@MainActor
final class SearchService: ObservableObject {
    @Published private(set) var results: [SearchResult] = []
    @Published private(set) var isSearching = false
    @Published private(set) var failedPlugins: [String: String] = [:]
    @Published private(set) var perSourceProgress: [String: SearchSourceProgress] = [:]
    /// Cover-URL reachability, keyed by `SearchResult.id`. Only the
    /// first 20 merged results are checked; absent means untested.
    @Published private(set) var reachable: [String: Bool] = [:]

    private var pluginManager: PluginManager?
    private var tvBoxManager: TVBoxManager?
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0

    init(pluginManager: PluginManager? = nil) {
        self.pluginManager = pluginManager
    }

    /// Bind to the app's shared managers (see ListingService).
    func bind(to manager: PluginManager, tvBoxManager: TVBoxManager? = nil) {
        pluginManager = manager
        self.tvBoxManager = tvBoxManager
    }

    /// Cancel the in-flight search, if any.
    func cancel() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
    }

    func search(query: String) async {
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let task = Task<Void, Never> { [weak self] in
            _ = await self?.performSearch(query: query)
        }
        searchTask = task
        await task.value
        if searchGeneration == generation { searchTask = nil }
    }

    private func performSearch(query: String) async {
        guard let pluginManager else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            failedPlugins = [:]
            perSourceProgress = [:]
            reachable = [:]
            return
        }
        isSearching = true
        defer { isSearching = false }

        let plugins = pluginManager.enabledPlugins
        // MacCMS sites (kind == .cms) speak the API searched here;
        // JS sites (kind == .js) are searched through their spider
        // runtime instead (see the second TVBox loop below).
        let tvBoxes = tvBoxManager?.configs.filter { $0.isEnabled && $0.kind == .cms } ?? []
        let tvBoxJS = tvBoxManager?.configs.filter { $0.isEnabled && $0.kind == .js } ?? []
        perSourceProgress = Dictionary(
            uniqueKeysWithValues: plugins.map {
                ($0.id, SearchSourceProgress(pluginId: $0.id, state: .searching, resultCount: 0))
            }
        )
        for config in tvBoxes {
            perSourceProgress["tvbox:\(config.id)"] = SearchSourceProgress(
                pluginId: "tvbox:\(config.id)", state: .searching, resultCount: 0)
        }
        for config in tvBoxJS {
            perSourceProgress["tvbox:\(config.id)"] = SearchSourceProgress(
                pluginId: "tvbox:\(config.id)", state: .searching, resultCount: 0)
        }

        let merged: [SearchResult]
        do {
            merged = try await withThrowingTaskGroup(of: (String, Result<[SearchResult], Error>).self) { group in
                for plugin in plugins {
                    group.addTask {
                        do {
                            // Use the unwrapped local `pluginManager`, not
                            // `self.pluginManager` (an Optional): member
                            // access on the Optional does not compile.
                            let hits = try await pluginManager.search(trimmed, on: plugin)
                            return (plugin.id, .success(hits))
                        } catch {
                            return (plugin.id, .failure(error))
                        }
                    }
                }
                // TVBox cinema sites speak MacCMS directly, so they are
                // queried in the same pass and merged into the same list.
                for config in tvBoxes {
                    let site = TVBoxSite(
                        name: config.name,
                        api: config.apiURL,
                        searchable: true,
                        ext: config.ext
                    )
                    group.addTask {
                        let items = await TVBoxCMSClient.search(
                            site: site, query: trimmed, configId: config.id)
                        return ("tvbox:\(config.id)", .success(items.map { SearchResult(item: $0, score: 0.8) }))
                    }
                }
                // TVBox JS sites have no MacCMS endpoint; their spider
                // runtime answers `search` with the same TVBox vod shape.
                for config in tvBoxJS {
                    group.addTask {
                        let items = await TVBoxSpiderClient.shared.search(config: config, query: trimmed)
                        return ("tvbox:\(config.id)", .success(items.map { SearchResult(item: $0, score: 0.8) }))
                    }
                }
                var all: [SearchResult] = []
                var failures: [String: String] = [:]
                for try await (pluginId, result) in group {
                    switch result {
                    case .success(let hits):
                        all.append(contentsOf: hits)
                        self.perSourceProgress[pluginId] = SearchSourceProgress(
                            pluginId: pluginId, state: .done, resultCount: hits.count)
                    case .failure(let error):
                        failures[pluginId] = error.localizedDescription
                        self.perSourceProgress[pluginId] = SearchSourceProgress(
                            pluginId: pluginId, state: .failed(error.localizedDescription), resultCount: 0)
                    }
                }
                self.failedPlugins = failures
                return all
            }
        } catch is CancellationError {
            return
        } catch {
            return
        }
        guard !Task.isCancelled else { return }

        var seen = Set<String>()
        let deduped = merged.filter { seen.insert($0.id).inserted }
        results = deduped
        await checkReachability(for: Array(deduped.prefix(20)))
        guard !Task.isCancelled else { return }
        // Rank: reachable first, then pinyin/fuzzy match score against
        // the query, then the plugin's own score, then title.
        let scored = deduped.map { (result: $0, pinyin: PinyinSearch.score(query: trimmed, title: $0.item.title)) }
        results = scored.sorted {
            let aReachable = reachable[$0.result.id] == true
            let bReachable = reachable[$1.result.id] == true
            if aReachable != bReachable { return aReachable }
            if $0.pinyin != $1.pinyin { return $0.pinyin > $1.pinyin }
            if $0.result.score != $1.result.score { return $0.result.score > $1.result.score }
            return $0.result.item.title < $1.result.item.title
        }.map(\.result)
    }

    /// HEAD each result's cover URL (3 s timeout) and record whether
    /// it answers. Limited to the caller's sample (first 20 results).
    private func checkReachability(for sample: [SearchResult]) async {
        let checked = await withTaskGroup(of: (String, Bool).self) { group in
            for result in sample {
                guard let coverURL = result.item.coverURL else { continue }
                group.addTask {
                    var request = URLRequest(url: coverURL, timeoutInterval: 3)
                    request.httpMethod = "HEAD"
                    do {
                        let (_, response) = try await URLSession.shared.data(for: request)
                        if let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
                            return (result.id, true)
                        }
                        return (result.id, false)
                    } catch {
                        return (result.id, false)
                    }
                }
            }
            var out: [String: Bool] = [:]
            for await (id, ok) in group { out[id] = ok }
            return out
        }
        for (id, ok) in checked { reachable[id] = ok }
    }

    func clear() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        results = []
        failedPlugins = [:]
        perSourceProgress = [:]
        reachable = [:]
    }
}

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
