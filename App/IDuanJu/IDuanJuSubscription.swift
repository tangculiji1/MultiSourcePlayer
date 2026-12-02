// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation

// MARK: - i短剧 subscription
//
// The i短剧 plugin index is a `subscription.json` like:
//
//     {"name": "…", "plugins": [
//        {"id": "com.iduanju.hongguo", "name": "红果短剧", "version": "2.0.4",
//         "type": "shortdrama", "adult": false, "description": "…",
//         "manifest": "packages/hongguo.idjplugin"}]}
//
// and each `.idjplugin` is one JSON document holding the manifest plus
// the plugin's source files:
//
//     {"manifest": {id, name, version, type, author:{name}, entry:"main.js",
//                   permissions:{http:[…]}, integrity:{files:{"main.js":"sha256-…"}}},
//      "files": {"main.js": "<source text>"}}
//
// Import downloads the packages and installs them as plugins speaking the
// `engine: "iduanju"` contract (see IDuanJuRuntime).

// MARK: - Recommended subscription
//
// The community i短剧 plugin index the app suggests in 插件管理 →
// 推荐订阅. Only this URL is stored in the app — the document is
// fetched fresh every time the picker opens, so the list follows the
// publisher's updates, and no plugin code is ever bundled with the
// app. Subscribing only saves the URL; the user then picks which
// plugins to install, one by one, in the picker sheet.
enum RecommendedIDuanJuSubscription {
    static let name = "i短剧插件订阅"
    static let url = URL(string: "https://my-name-is-alan.github.io/idj-plugins/subscription.json")!
}

struct IDuanJuSubscriptionEntry: Decodable, Identifiable {
    var id: String
    var name: String
    var version: String?
    var type: String?
    var adult: Bool?
    var description: String?
    var manifest: String

    var kind: ContentKind {
        switch (type ?? "").lowercased() {
        case "shortdrama", "short_drama": return .shortDrama
        case "comic", "manga": return .manga
        case "novel": return .novel
        case "live": return .live
        default: return .video
        }
    }
}

struct IDuanJuSubscriptionDocument: Decodable {
    var name: String?
    var plugins: [IDuanJuSubscriptionEntry]
}

enum IDuanJuImportError: LocalizedError {
    case badDocument(String)
    case badPackage(String)
    case missingSource(String)

    var errorDescription: String? {
        switch self {
        case .badDocument(let detail): return "订阅解析失败：\(detail)"
        case .badPackage(let detail): return "插件包解析失败：\(detail)"
        case .missingSource(let name): return "插件包缺少源码文件：\(name)"
        }
    }
}

enum IDuanJuImporter {
    /// Parse the subscription document. `base` is the subscription's own
    /// URL, used to resolve relative `manifest` paths.
    static func parse(_ data: Data) throws -> IDuanJuSubscriptionDocument {
        do {
            let document = try JSONDecoder().decode(IDuanJuSubscriptionDocument.self, from: data)
            guard !document.plugins.isEmpty else {
                throw IDuanJuImportError.badDocument("订阅里没有插件")
            }
            return document
        } catch let error as IDuanJuImportError {
            throw error
        } catch {
            throw IDuanJuImportError.badDocument(error.localizedDescription)
        }
    }

    /// Download one `.idjplugin`, convert it, install it, and return the
    /// installed plugin. The manifest's own `sha256` is dropped: i短剧
    /// publishes its digests as `sha256-<base64>`, which this app's hex
    /// check does not speak.
    @MainActor
    static func install(
        entry: IDuanJuSubscriptionEntry,
        base: URL?,
        pluginManager: PluginManager
    ) async throws -> InstalledPlugin {
        let url = try packageURL(for: entry, base: base)
        guard url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" else {
            throw IDuanJuImportError.badPackage("插件包地址不是 http(s)")
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw IDuanJuImportError.badPackage("下载返回 HTTP \(http.statusCode)")
        }
        guard data.count <= PluginLimits.maxSourceBytes * 8 else {
            throw PluginError.limitExceeded("i短剧 插件包过大")
        }
        return try installPackage(data: data, entry: entry, pluginManager: pluginManager)
    }

    @MainActor
    static func installPackage(
        data: Data,
        entry: IDuanJuSubscriptionEntry,
        pluginManager: PluginManager
    ) throws -> InstalledPlugin {
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let root = raw as? [String: Any],
              let manifestDict = root["manifest"] as? [String: Any],
              let files = root["files"] as? [String: Any] else {
            throw IDuanJuImportError.badPackage("不是 .idjplugin 文档")
        }
        let entryName = (manifestDict["entry"] as? String) ?? "main.js"
        guard let source = files[entryName] as? String else {
            throw IDuanJuImportError.missingSource(entryName)
        }
        let manifest = try manifest(from: manifestDict, entry: entry, entryName: entryName)
        return try pluginManager.install(source: source, manifest: manifest)
    }

    // MARK: - Conversion

    private static func packageURL(for entry: IDuanJuSubscriptionEntry, base: URL?) throws -> URL {
        if let absolute = URL(string: entry.manifest), absolute.scheme != nil {
            return absolute
        }
        guard let base else {
            throw IDuanJuImportError.badPackage("没有订阅地址，无法解析相对路径 \(entry.manifest)")
        }
        let trimmed = entry.manifest.hasPrefix("/") ? String(entry.manifest.dropFirst()) : entry.manifest
        return base.appendingPathComponent(trimmed)
    }

    private static func manifest(
        from dict: [String: Any],
        entry: IDuanJuSubscriptionEntry,
        entryName: String
    ) throws -> PluginManifest {
        let id = (dict["id"] as? String) ?? entry.id
        guard !id.isEmpty else { throw IDuanJuImportError.badPackage("插件没有 id") }
        let name = (dict["name"] as? String) ?? entry.name
        let version = (dict["version"] as? String) ?? entry.version ?? "0.0.0"
        let description = (dict["description"] as? String) ?? entry.description ?? ""

        var author = "i短剧插件"
        if let dictAuthor = dict["author"] as? [String: Any],
           let authorName = dictAuthor["name"] as? String, !authorName.isEmpty {
            author = authorName
        } else if let text = dict["author"] as? String, !text.isEmpty {
            author = text
        }

        var domains: [String] = []
        if let permissions = dict["permissions"] as? [String: Any],
           let http = permissions["http"] as? [String] {
            domains = http.map { $0.hasPrefix("*.") ? String($0.dropFirst(2)) : $0 }
        }
        if let media = (dict["permissions"] as? [String: Any])?["media"] as? [String] {
            for host in media {
                let clean = host.hasPrefix("*.") ? String(host.dropFirst(2)) : host
                if !domains.contains(clean) { domains.append(clean) }
            }
        }

        let kind = entry.kind
        let loginURL = (dict["loginUrl"] as? String).flatMap(URL.init(string:))

        return PluginManifest(
            id: id,
            name: name,
            version: version,
            author: author,
            description: description,
            license: "未声明（i短剧插件）",
            main: entryName,
            kinds: [kind],
            homepage: loginURL,
            minAppVersion: (dict["minAppVersion"] as? String) ?? "0.1.0",
            pluginType: PluginType(contentKind: kind),
            allowedDomains: domains,
            sha256: nil,
            ed25519Signature: nil,
            engine: "iduanju"
        )
    }
}

// MARK: - Response adapters

/// Turns the JSON i短剧 plugins return into this app's models.
///
/// Item:    `{id, title, cover, episodeCount, updatedAtMs, description}`
/// Detail:  `{title, cover, description, episodes:[{id, title}]}`
/// Play:    `{url}` (or `{data:{url}}`)
enum IDuanJuAdapter {
    static func items(from raw: Any, pluginId: String, kind: ContentKind) -> [MediaItem] {
        let list = array(from: raw)
        var out: [MediaItem] = []
        for entry in list {
            guard let dict = entry as? [String: Any],
                  let id = string(dict["id"]), let title = string(dict["title"]) else { continue }
            let cover = string(dict["cover"]).flatMap { URL(string: $0) }
                ?? string(dict["coverUrl"]).flatMap { URL(string: $0) }
            let count = (dict["episodeCount"] as? NSNumber)?.intValue
            var updated: Date?
            if let ms = (dict["updatedAtMs"] as? NSNumber)?.doubleValue, ms > 0 {
                updated = Date(timeIntervalSince1970: ms / 1000)
            }
            // i短剧 items carry `remarks` ("全122集"), `author` and `tags`;
            // there is no long `description` on a list row.
            let summary = string(dict["description"]) ?? string(dict["remarks"])
            let tags = (dict["tags"] as? [Any])?.compactMap { string($0) } ?? []
            out.append(MediaItem(
                id: id,
                pluginId: pluginId,
                kind: kind,
                title: title,
                author: string(dict["author"]),
                coverURL: cover,
                description: summary,
                tags: tags,
                episodeCount: count,
                updatedAt: updated
            ))
        }
        return out
    }

    static func categories(from raw: Any, kind: ContentKind) -> [SourceCategory] {
        guard let dict = raw as? [String: Any],
              let list = dict["categories"] as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let id = string(entry["id"]), let name = string(entry["name"]) else { return nil }
            return SourceCategory(id: id, name: name, kind: kind)
        }
    }

    /// Episodes come either as a flat `episodes` array or, as i短剧 does
    /// it, grouped by line: `lines: [{name, episodes: [{id, name}]}]`.
    /// PluginEpisode ids are encoded as `seriesId|episodeId` so `playURL`
    /// can rebuild the pair the plugin's `play` expects.
    static func episodes(from raw: Any, mediaId: String) -> [PluginEpisode] {
        guard let dict = raw as? [String: Any] else { return [] }
        var entries: [[String: Any]] = []
        if let list = dict["episodes"] as? [[String: Any]] {
            entries = list
        } else if let lines = dict["lines"] as? [[String: Any]] {
            for line in lines {
                if let list = line["episodes"] as? [[String: Any]] { entries += list }
            }
        }
        var out: [PluginEpisode] = []
        for (index, entry) in entries.enumerated() {
            guard let episodeId = string(entry["id"]) ?? (entry["id"] as? NSNumber)?.stringValue else { continue }
            let title = string(entry["title"]) ?? string(entry["name"]) ?? "第 \(index + 1) 集"
            // Some plugins already hand out a playable URL in `detail`;
            // when they don't, the feed resolves it through `play` on demand.
            let playURL = string(entry["url"]).flatMap { URL(string: $0) }
            let duration = (entry["duration"] as? NSNumber)?.doubleValue
            out.append(PluginEpisode(
                // A plugin may reuse the same episode id across lines, and
                // duplicate ids crash SwiftUI's ForEach/TabView, so the
                // position is part of the identity. Playback strips it.
                id: "\(mediaId)|\(episodeId)#\(index)",
                mediaId: mediaId,
                index: index,
                title: title,
                duration: (duration ?? 0) > 0 ? duration : nil,
                playURL: playURL
            ))
        }
        return out
    }

    static func detail(from raw: Any, pluginId: String, mediaId: String) -> MediaItem? {
        guard let dict = raw as? [String: Any],
              let title = string(dict["title"]) else { return nil }
        let cover = string(dict["cover"]).flatMap { URL(string: $0) }
        let count = (dict["totalEps"] as? NSNumber)?.intValue
            ?? (dict["episodes"] as? [Any])?.count
        let tags = (dict["tags"] as? [Any])?.compactMap { string($0) } ?? []
        return MediaItem(
            id: mediaId,
            pluginId: pluginId,
            kind: .video,
            title: title,
            author: string(dict["author"]),
            coverURL: cover,
            description: string(dict["desc"]) ?? string(dict["description"]),
            tags: tags,
            episodeCount: count
        )
    }

    /// `play` returns a stream list (`{streams:[{url}], expiresAt}`) or,
    /// on simpler plugins, `{url}` / `{data:{url}}` / a bare URL string.
    static func playURL(from raw: Any) -> URL? {
        if let text = raw as? String, let url = URL(string: text) { return url }
        guard let dict = raw as? [String: Any] else { return nil }
        if let text = string(dict["url"]), let url = URL(string: text) { return url }
        if let data = dict["data"] as? [String: Any],
           let text = string(data["url"]), let url = URL(string: text) { return url }
        if let streams = dict["streams"] as? [[String: Any]] {
            for stream in streams {
                if let text = string(stream["url"]), let url = URL(string: text) { return url }
            }
        }
        return nil
    }

    // MARK: Helpers

    private static func array(from raw: Any) -> [Any] {
        if let list = raw as? [Any] { return list }
        if let dict = raw as? [String: Any], let list = dict["items"] as? [Any] { return list }
        return []
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }
}

private extension PluginType {
    init(contentKind: ContentKind) {
        switch contentKind {
        case .shortDrama: self = .shortDrama
        case .video: self = .video
        case .manga: self = .comic
        case .live: self = .live
        case .novel: self = .novel
        }
    }
}
