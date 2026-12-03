// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Installed plugin

/// One installed plugin: its manifest plus where its source lives.
/// The source is stored in the app's Application Support directory, never
/// in the bundle, so installing a plugin cannot modify the shipped app.
struct InstalledPlugin: Codable, Hashable, Identifiable {
    var manifest: PluginManifest
    var isEnabled: Bool
    var sourceURL: URL

    var id: String { manifest.id }
}

// MARK: - Plugin manager

/// Owns plugin life-cycle: install, enable/disable, remove, list, and
/// call. Each enabled plugin gets its own runtime instance, so one
/// plugin can never read another plugin's state.
///
/// Install sources:
///  - a local `.js` file (via the document picker in PluginManagerView);
///  - a `https` URL that returns a `.js` file (downloaded once, then
///    stored locally — the plugin never fetches its own updates);
///  - the bundled sample plugin, installed on first launch.
///
/// Plugins are NOT code-reviewed by the app. Treat every plugin as
/// untrusted: it runs only inside the sandboxed runtime, and it must
/// respect copyright and the terms of every site it touches.
@MainActor
final class PluginManager: ObservableObject {
    @Published private(set) var plugins: [InstalledPlugin] = []
    @Published private(set) var engineName: String = ""

    /// One runtime per plugin id. Created lazily on first use.
    private var runtimes: [String: any PluginRuntime] = [:]

    private let storeURL: URL
    private let fileManager = FileManager.default
    private let decoder = JSONDecoder()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    /// Where installed plugins and the plugin registry live.
    nonisolated static func defaultStoreURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Plugins", isDirectory: true)
    }

    init(storeURL: URL = PluginManager.defaultStoreURL()) {
        self.storeURL = storeURL
        self.engineName = PluginRuntimeFactory.make().engineName
        try? fileManager.createDirectory(at: storeURL, withIntermediateDirectories: true)
        loadRegistry()
        installBundledSampleIfNeeded()
    }

    // MARK: - Registry

    private var registryURL: URL { storeURL.appendingPathComponent("registry.json") }

    private func loadRegistry() {
        guard let data = try? Data(contentsOf: registryURL),
              let saved = try? decoder.decode([InstalledPlugin].self, from: data) else {
            plugins = []
            return
        }
        // Drop entries whose source file vanished (e.g. user deleted it).
        plugins = saved.filter { fileManager.fileExists(atPath: $0.sourceURL.path) }
    }

    private func saveRegistry() {
        guard let data = try? encoder.encode(plugins) else { return }
        try? data.write(to: registryURL, options: [.atomic])
    }

    // MARK: - Install / remove / enable

    /// Install a plugin from its source text and manifest.
    /// - Throws: `.limitExceeded` when the source is too big, or a decoding
    ///   error when the manifest is invalid.
    func install(source: String, manifest: PluginManifest) throws -> InstalledPlugin {
        guard source.utf8.count <= PluginLimits.maxSourceBytes else {
            throw PluginError.limitExceeded("Plugin source exceeds \(PluginLimits.maxSourceBytes) bytes")
        }
        // v2 manifest integrity: when the manifest carries a SHA-256,
        // the source must match it exactly, or the install is refused.
        if let expected = manifest.sha256?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expected.isEmpty,
           SHA256.hex(of: source).lowercased() != expected.lowercased() {
            throw PluginError.invalidResponse("SHA-256 校验失败")
        }
        let dir = storeURL.appendingPathComponent(manifest.id, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let sourceURL = dir.appendingPathComponent(manifest.main)
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        let installed = InstalledPlugin(manifest: manifest, isEnabled: true, sourceURL: sourceURL)
        if let index = plugins.firstIndex(where: { $0.id == manifest.id }) {
            plugins[index] = installed
        } else {
            plugins.append(installed)
        }
        runtimes.removeValue(forKey: manifest.id)
        saveRegistry()
        return installed
    }

    /// Install a plugin from a local `.js` file plus a manifest JSON file.
    func install(fromJSFile jsURL: URL, manifestURL: URL) throws -> InstalledPlugin {
        let source = try String(contentsOf: jsURL, encoding: .utf8)
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try decoder.decode(PluginManifest.self, from: manifestData)
        return try install(source: source, manifest: manifest)
    }

    /// Download a plugin's `.js` source from a `https` URL, then install it
    /// with the manifest supplied alongside it.
    func install(fromRemoteJS jsURL: URL, manifest: PluginManifest) async throws -> InstalledPlugin {
        guard jsURL.scheme?.lowercased() == "https" else {
            throw PluginError.fetchNotAllowed("Plugin downloads require https")
        }
        // When the manifest declares an allow-list, the download URL
        // itself must be on it.
        if !manifest.allowedDomains.isEmpty,
           !DomainAllowlist.isAllowed(url: jsURL, allowedDomains: manifest.allowedDomains) {
            throw PluginError.fetchNotAllowed("插件下载地址不在 manifest 声明的域名白名单内")
        }
        let (data, _) = try await URLSession.shared.data(from: jsURL)
        guard data.count <= PluginLimits.maxSourceBytes else {
            throw PluginError.limitExceeded("Plugin source exceeds \(PluginLimits.maxSourceBytes) bytes")
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw PluginError.loadFailed("Plugin source is not valid UTF-8")
        }
        return try install(source: source, manifest: manifest)
    }

    func remove(_ plugin: InstalledPlugin) {
        runtimes[plugin.id]?.reset()
        runtimes.removeValue(forKey: plugin.id)
        try? fileManager.removeItem(at: storeURL.appendingPathComponent(plugin.id, isDirectory: true))
        plugins.removeAll { $0.id == plugin.id }
        saveRegistry()
    }

    func setEnabled(_ plugin: InstalledPlugin, enabled: Bool) {
        guard let index = plugins.firstIndex(where: { $0.id == plugin.id }) else { return }
        plugins[index].isEnabled = enabled
        if !enabled {
            runtimes[plugin.id]?.reset()
            runtimes.removeValue(forKey: plugin.id)
        }
        saveRegistry()
    }

    var enabledPlugins: [InstalledPlugin] { plugins.filter(\.isEnabled) }

    // MARK: - Calling plugins

    /// The runtime for a plugin, loading its source on first use.
    ///
    /// i短剧 plugins (`engine == "iduanju"`) speak a different contract
    /// (`export default { home, category, search, detail, play }` plus a
    /// `host.*` bridge) and run on `IDuanJuRuntime`; everything else uses
    /// this app's own QuickJS plugin API.
    private func runtime(for plugin: InstalledPlugin) async throws -> any PluginRuntime {
        if let runtime = runtimes[plugin.id] { return runtime }
        let source = try String(contentsOf: plugin.sourceURL, encoding: .utf8)
        let runtime: any PluginRuntime
        if plugin.manifest.engine == "iduanju" {
            let stateURL = storeURL.appendingPathComponent("IDuanJuState", isDirectory: true)
            runtime = IDuanJuRuntime(storageDirectory: stateURL)
        } else {
            runtime = PluginRuntimeFactory.make()
        }
        try await runtime.load(source: source, pluginId: plugin.id)
        runtimes[plugin.id] = runtime
        return runtime
    }

    /// Call a plugin function and decode the JSON result.
    func call<T: Decodable & Sendable>(_ function: String, on plugin: InstalledPlugin, arguments: [Any] = []) async throws -> T {
        let runtime = try await runtime(for: plugin)
        // `runtime` and `arguments` are MainActor-isolated, but the
        // runtime's methods are nonisolated async: Swift 6 refuses to
        // send them across (run #62: "sending ... risks causing data
        // races"). They ride in a `Sendable` box and the call happens
        // in the box's own nonisolated method, so nothing
        // MainActor-isolated ever crosses the boundary.
        let boxed = UncheckedPluginCall(runtime: runtime, arguments: arguments)
        do {
            return try await boxed.call(function)
        } catch let error as PluginError {
            if case .callTimedOut = error {
                // A timed-out runtime is untrustworthy: throw it away so
                // the next call starts from a fresh context.
                boxed.reset()
                runtimes.removeValue(forKey: plugin.id)
            }
            throw error
        }
    }

    // Convenience wrappers over the plugin API (see plugin-api.d.ts).

    func search(_ query: String, on plugin: InstalledPlugin) async throws -> [SearchResult] {
        if plugin.manifest.engine == "iduanju" {
            let raw = try await callJSON("search", on: plugin, arguments: [["keyword": query, "page": 1]])
            return IDuanJuAdapter
                .items(from: raw, pluginId: plugin.id, kind: plugin.manifest.kinds.first ?? .shortDrama)
                .map { SearchResult(item: $0, score: 1.0) }
        }
        let items: [MediaItem] = try await call("search", on: plugin, arguments: [query])
        // Plugins never send pluginId (see MediaItem's decoder); the
        // host stamps it so results keep their provenance.
        return items.map { item in
            var item = item
            item.pluginId = plugin.id
            return SearchResult(item: item, score: 1.0)
        }
    }

    func categories(on plugin: InstalledPlugin) async throws -> [SourceCategory] {
        if plugin.manifest.engine == "iduanju" {
            let raw = try await callJSON("home", on: plugin)
            return IDuanJuAdapter.categories(from: raw, kind: plugin.manifest.kinds.first ?? .shortDrama)
        }
        return try await call("categories", on: plugin)
    }

    func list(category: String, page: Int, on plugin: InstalledPlugin) async throws -> [MediaItem] {
        if plugin.manifest.engine == "iduanju" {
            var effective = category
            // The browse grids ask every plugin for "all"; i短剧 plugins
            // only answer real category ids (`rank:all:hot`, …), so fall
            // back to the first category their home() advertises.
            if effective.isEmpty || effective == "all" {
                let home = try await callJSON("home", on: plugin)
                effective = IDuanJuAdapter
                    .categories(from: home, kind: plugin.manifest.kinds.first ?? .shortDrama)
                    .first?.id ?? ""
            }
            guard !effective.isEmpty else { return [] }
            let raw = try await callJSON(
                "category",
                on: plugin,
                arguments: [["id": effective, "page": page]]
            )
            return IDuanJuAdapter.items(
                from: raw,
                pluginId: plugin.id,
                kind: plugin.manifest.kinds.first ?? .shortDrama
            )
        }
        let items: [MediaItem] = try await call("list", on: plugin, arguments: [category, page])
        return items.map { item in
            var item = item
            item.pluginId = plugin.id
            return item
        }
    }

    func detail(id: String, on plugin: InstalledPlugin) async throws -> MediaItem {
        if plugin.manifest.engine == "iduanju" {
            let raw = try await callJSON("detail", on: plugin, arguments: [["id": id]])
            guard let item = IDuanJuAdapter.detail(from: raw, pluginId: plugin.id, mediaId: id) else {
                throw PluginError.invalidResponse("插件没有返回详情：\(id)")
            }
            return item
        }
        var item: MediaItem = try await call("detail", on: plugin, arguments: [id])
        item.pluginId = plugin.id
        return item
    }

    func episodes(id: String, on plugin: InstalledPlugin) async throws -> [PluginEpisode] {
        if plugin.manifest.engine == "iduanju" {
            let raw = try await callJSON("detail", on: plugin, arguments: [["id": id]])
            return IDuanJuAdapter.episodes(from: raw, mediaId: id)
        }
        return try await call("episodes", on: plugin, arguments: [id])
    }

    func chapters(id: String, on plugin: InstalledPlugin) async throws -> [Chapter] {
        try await call("chapters", on: plugin, arguments: [id])
    }

    func playURL(episodeId: String, on plugin: InstalledPlugin) async throws -> URL {
        if plugin.manifest.engine == "iduanju" {
            // PluginEpisode ids are `seriesId|episodeId#position` (see
            // IDuanJuAdapter; the position suffix keeps them unique).
            let parts = episodeId.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else {
                throw PluginError.invalidResponse("i短剧 集器的 episodeId 不是 series|episode 形式")
            }
            let rawEpisodeId = parts[1].split(separator: "#", maxSplits: 1).first.map(String.init) ?? parts[1]
            let raw = try await callJSON(
                "play",
                on: plugin,
                arguments: [["id": parts[0], "episodeId": rawEpisodeId]]
            )
            guard let url = IDuanJuAdapter.playURL(from: raw) else {
                throw PluginError.invalidResponse("插件没有返回播放地址：\(episodeId)")
            }
            return url
        }
        let result: [String: String] = try await call("playUrl", on: plugin, arguments: [episodeId])
        guard let raw = result["url"], let url = URL(string: raw) else {
            throw PluginError.invalidResponse("Plugin did not return a play URL for \(episodeId)")
        }
        return url
    }

    func pages(chapterId: String, on plugin: InstalledPlugin) async throws -> [PluginMangaPage] {
        try await call("pages", on: plugin, arguments: [chapterId])
    }

    /// Raw-JSON call. Used by `fetchable` below and by debugging tools.
    func callJSON(_ function: String, on plugin: InstalledPlugin, arguments: [Any] = []) async throws -> Any {
        let runtime = try await runtime(for: plugin)
        // Same Swift 6 crossing as `call` above: the runtime and
        // arguments ride in a `Sendable` box (see `UncheckedPluginCall`).
        let boxed = UncheckedPluginCall(runtime: runtime, arguments: arguments)
        do {
            return try await boxed.callJSON(function).value
        } catch let error as PluginError {
            if case .callTimedOut = error {
                boxed.reset()
                runtimes.removeValue(forKey: plugin.id)
            }
            throw error
        }
    }

    // MARK: - Host-mediated fetching (the QuickJS fetch protocol)

    /// Ask a plugin for data, fetching a URL for it first when it asks.
    ///
    /// The vendored QuickJS engine gives JS no network at all, so a
    /// plugin that needs the network returns `{ "fetchUrl": "https://…" }`
    /// instead of data. The host — never the plugin — fetches that URL
    /// (https only, size-capped, via `HostFetchBridge`) and calls the
    /// plugin's `parse` function with the fetched text:
    /// `parseFunction({ "text": "<fetched body>" })`.
    /// If the plugin returns data directly, it is decoded as `T`.
    func fetchable<T: Decodable & Sendable>(
        _ plugin: InstalledPlugin,
        requestFunction: String,
        requestArgument: some Encodable,
        parseFunction: String
    ) async throws -> T {
        let argData = try JSONEncoder().encode(requestArgument)
        let argObject = try JSONSerialization.jsonObject(with: argData)
        let raw = try await callJSON(requestFunction, on: plugin, arguments: [argObject])
        if let dict = raw as? [String: Any],
           let urlString = dict["fetchUrl"] as? String,
           let url = URL(string: urlString) {
            // The plugin may only fetch hosts its manifest allow-lists.
            guard DomainAllowlist.isAllowed(url: url, allowedDomains: plugin.manifest.allowedDomains) else {
                throw PluginError.fetchNotAllowed("不在插件声明的域名白名单内")
            }
            let textData = try await HostFetchBridge().fetch(url: url)
            let text = String(decoding: textData, as: UTF8.self)
            return try await call(parseFunction, on: plugin, arguments: [["text": text]])
        }
        let rawData = try JSONSafety.jsonData(from: raw, options: [.fragmentsAllowed])
        return try JSONDecoder().decode(T.self, from: rawData)
    }

    // MARK: - Bundled sample plugin

    /// The sample plugin ships in the app bundle and returns only
    /// placeholder manga pages (two chapters of picsum.photos images).
    /// It contains no video at all since 2026-12-02, when the demo
    /// videos were removed from the app. It exists so a fresh install
    /// can show the manga tab working — video only ever comes from
    /// plugins and sources the user adds.
    private func installBundledSampleIfNeeded() {
        guard !plugins.contains(where: { $0.id == "sample-public-domain" }) else { return }
        guard let manifestURL = Bundle.main.url(forResource: "sample-manifest", withExtension: "json"),
              let jsURL = Bundle.main.url(forResource: "sample-public-domain", withExtension: "js"),
              let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? decoder.decode(PluginManifest.self, from: manifestData),
              let source = try? String(contentsOf: jsURL, encoding: .utf8) else {
            // In Xcode the sample files are bundle resources; if they are
            // missing (e.g. a misconfigured target) the app still runs —
            // it simply starts with no plugins installed.
            return
        }
        _ = try? install(source: source, manifest: manifest)
    }
}

// MARK: - Fetchable payload (QuickJS host-fetch protocol)

/// The wire shape of a plugin function that may ask the host to fetch.
/// A plugin returns either the payload directly (e.g. `items`) or
/// `{ "fetchUrl": "https://…" }`; see `PluginManager.fetchable`.
/// The host — never the plugin — decides what to fetch.
struct Fetchable<T: Decodable>: Decodable {
    var fetchUrl: URL?
    var items: [T]?

    // Detail-shaped payloads reuse the same struct via these aliases.
    var episodes: [PluginEpisode]?
    var chapters: [Chapter]?
    var pages: [PluginMangaPage]?
    var playUrl: URL?
}
