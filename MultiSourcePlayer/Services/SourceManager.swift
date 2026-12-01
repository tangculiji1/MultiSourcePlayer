// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Managed source

/// Which family a unified source belongs to.
enum ManagedSourceKind {
    case plugin
    case tvbox

    var displayName: String {
        switch self {
        case .plugin: return "插件"
        case .tvbox: return "TVBox"
        }
    }
}

/// One row of the unified source list: a plugin or a TVBox config.
/// `id` is namespaced (`plugin:<pluginId>` / `tvbox:<configId>`) so
/// the two families can never collide.
struct ManagedSource: Identifiable {
    var id: String
    var name: String
    var kind: ManagedSourceKind
    var isEnabled: Bool
    var latencyMs: Double?
    var lastUpdated: Date?
}

// MARK: - Source manager

/// A unified source list over installed plugins and TVBox configs.
///
/// Enable/disable overrides are persisted as JSON in
/// Application Support/Sources/overrides.json (keyed by the
/// namespaced `ManagedSource.id`) and applied on top of each
/// source's own enabled flag, so toggling here never rewrites the
/// plugin registry or the TVBox config file directly — the change is
/// also pushed through to the owning manager.
@MainActor
final class SourceManager: ObservableObject {
    @Published private(set) var sources: [ManagedSource] = []

    private var overrides: [String: Bool] = [:]
    private let overridesURL: URL
    private let fileManager = FileManager.default

    nonisolated static func defaultOverridesURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("overrides.json")
    }

    init(overridesURL: URL = SourceManager.defaultOverridesURL()) {
        self.overridesURL = overridesURL
        loadOverrides()
    }

    // MARK: - Overrides persistence

    private func loadOverrides() {
        guard let data = try? Data(contentsOf: overridesURL),
              let saved = try? JSONDecoder().decode([String: Bool].self, from: data) else {
            overrides = [:]
            return
        }
        overrides = saved
    }

    private func saveOverrides() {
        guard let data = try? JSONEncoder().encode(overrides) else { return }
        try? fileManager.createDirectory(
            at: overridesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: overridesURL, options: [.atomic])
    }

    // MARK: - List

    /// Rebuild the unified list from the current plugins and TVBox
    /// configs, applying persisted enable/disable overrides. Plugin
    /// latencies measured by `speedTestAll` are kept across refreshes.
    func refresh(pluginManager: PluginManager, tvBoxManager: TVBoxManager) {
        var list: [ManagedSource] = pluginManager.plugins.map { plugin in
            let id = "plugin:\(plugin.id)"
            return ManagedSource(
                id: id,
                name: plugin.manifest.name,
                kind: .plugin,
                isEnabled: overrides[id] ?? plugin.isEnabled,
                latencyMs: nil,
                lastUpdated: nil
            )
        }
        list += tvBoxManager.configs.map { config in
            let id = "tvbox:\(config.id)"
            return ManagedSource(
                id: id,
                name: config.name,
                kind: .tvbox,
                isEnabled: overrides[id] ?? config.isEnabled,
                latencyMs: config.lastLatencyMs,
                lastUpdated: config.lastTestedAt
            )
        }
        // Keep plugin latencies measured earlier; TVBox latencies come
        // from the configs themselves.
        for index in list.indices where list[index].kind == .plugin {
            if let old = sources.first(where: { $0.id == list[index].id }) {
                list[index].latencyMs = old.latencyMs
                list[index].lastUpdated = old.lastUpdated
            }
        }
        sources = list
    }

    /// Enable/disable a source: persist the override, push the change
    /// to the owning manager, then refresh the list.
    func setEnabled(_ source: ManagedSource, enabled: Bool, pluginManager: PluginManager, tvBoxManager: TVBoxManager) {
        overrides[source.id] = enabled
        saveOverrides()
        switch source.kind {
        case .plugin:
            let pluginId = String(source.id.dropFirst("plugin:".count))
            if let plugin = pluginManager.plugins.first(where: { $0.id == pluginId }) {
                pluginManager.setEnabled(plugin, enabled: enabled)
            }
        case .tvbox:
            let configId = String(source.id.dropFirst("tvbox:".count))
            if let config = tvBoxManager.configs.first(where: { $0.id == configId }) {
                tvBoxManager.setEnabled(config, enabled: enabled)
            }
        }
        refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
    }

    // MARK: - Speed test / update

    /// Speed-test every source concurrently (TaskGroup). Plugin latency
    /// is a small HEAD to the plugin's homepage when it has one, else
    /// nil; TVBox latency goes through `TVBoxManager.speedTest`, which
    /// persists the result on the config.
    func speedTestAll(pluginManager: PluginManager, tvBoxManager: TVBoxManager) async {
        let pluginLatencies = await withTaskGroup(of: (String, Double?).self) { group in
            for plugin in pluginManager.plugins {
                group.addTask {
                    guard let homepage = plugin.manifest.homepage else {
                        return (plugin.id, nil)
                    }
                    return (plugin.id, await Self.headLatency(homepage))
                }
            }
            var out: [String: Double?] = [:]
            for await (id, ms) in group { out[id] = ms }
            return out
        }
        for config in tvBoxManager.configs {
            _ = await tvBoxManager.speedTest(config)
        }
        refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
        for index in sources.indices where sources[index].kind == .plugin {
            let pluginId = String(sources[index].id.dropFirst("plugin:".count))
            if let ms = pluginLatencies[pluginId] ?? nil {
                sources[index].latencyMs = ms
                sources[index].lastUpdated = Date()
            }
        }
    }

    /// Re-read local manifests/configs and re-run speed tests. No
    /// network subscription fetching is ever done here.
    func updateAll(pluginManager: PluginManager, tvBoxManager: TVBoxManager) async {
        refresh(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
        await speedTestAll(pluginManager: pluginManager, tvBoxManager: tvBoxManager)
    }

    // MARK: - Helpers

    /// HEAD latency in milliseconds, or nil on failure. Any HTTP
    /// response counts as reachable; only transport errors fail.
    private static func headLatency(_ url: URL) async -> Double? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        let start = Date()
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard response is HTTPURLResponse else { return nil }
            return Date().timeIntervalSince(start) * 1000
        } catch {
            return nil
        }
    }
}
