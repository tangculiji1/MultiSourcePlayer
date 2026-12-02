// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Content kinds

/// The three content families the app aggregates. The app is a generic
/// framework: it ships with no real content sources. Only the bundled
/// sample plugin returns placeholder manga pages only — no video.
enum ContentKind: String, Codable, CaseIterable, Identifiable {
    case shortDrama = "short_drama"
    case video = "video"
    case manga = "manga"
    case live = "live"
    case novel = "novel"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shortDrama: return "短剧"
        case .video: return "视频"
        case .manga: return "漫画"
        case .live: return "直播"
        case .novel: return "小说"
        }
    }
}

/// idj1-compatible plugin type (iDuanJu). `comic` maps to `.manga` in
/// `ContentKind`; the raw string is kept so manifests round-trip.
enum PluginType: String, Codable, CaseIterable {
    case video, shortDrama = "shortdrama", comic, live, novel

    var kind: ContentKind {
        switch self {
        case .video: return .video
        case .shortDrama: return .shortDrama
        case .comic: return .manga
        case .live: return .live
        case .novel: return .novel
        }
    }
}

/// A category offered by a plugin (e.g. "动画", "纪录片", "连载中").
struct SourceCategory: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var kind: ContentKind

    init(id: String, name: String, kind: ContentKind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

// MARK: - Media

/// One title: a short drama, a video, or a manga series.
/// `pluginId` records which plugin supplied it, so results from several
/// plugins can be mixed in one list without losing provenance.
struct MediaItem: Codable, Hashable, Identifiable {
    var id: String
    var pluginId: String
    var kind: ContentKind
    var title: String
    var author: String?
    var coverURL: URL?
    var description: String?
    var tags: [String]
    var rating: Double?
    var episodeCount: Int?
    var chapterCount: Int?
    var updatedAt: Date?

    // Plugin JSON uses JS-style keys (coverUrl, imageUrl, …) and never
    // sends pluginId — the host stamps that in after decoding (see
    // PluginManager), so it defaults to "" here instead of failing
    // the whole decode. tags also defaults to [] when absent.
    enum CodingKeys: String, CodingKey {
        case id, pluginId, kind, title, author
        case coverURL = "coverUrl"
        case description, tags, rating, episodeCount, chapterCount, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId) ?? ""
        kind = try c.decode(ContentKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        coverURL = try c.decodeIfPresent(URL.self, forKey: .coverURL)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        episodeCount = try c.decodeIfPresent(Int.self, forKey: .episodeCount)
        chapterCount = try c.decodeIfPresent(Int.self, forKey: .chapterCount)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    init(
        id: String,
        pluginId: String,
        kind: ContentKind,
        title: String,
        author: String? = nil,
        coverURL: URL? = nil,
        description: String? = nil,
        tags: [String] = [],
        rating: Double? = nil,
        episodeCount: Int? = nil,
        chapterCount: Int? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.pluginId = pluginId
        self.kind = kind
        self.title = title
        self.author = author
        self.coverURL = coverURL
        self.description = description
        self.tags = tags
        self.rating = rating
        self.episodeCount = episodeCount
        self.chapterCount = chapterCount
        self.updatedAt = updatedAt
    }
}

/// One playable episode of a short drama or a video.
struct Episode: Codable, Hashable, Identifiable {
    var id: String
    var mediaId: String
    var index: Int
    var title: String
    var duration: TimeInterval?
    var playURL: URL?
    var thumbnailURL: URL?

    // Plugin JSON uses playUrl / thumbnailUrl (see plugin-api.d.ts).
    enum CodingKeys: String, CodingKey {
        case id, mediaId, index, title, duration
        case playURL = "playUrl"
        case thumbnailURL = "thumbnailUrl"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        mediaId = try c.decode(String.self, forKey: .mediaId)
        index = try c.decode(Int.self, forKey: .index)
        title = try c.decode(String.self, forKey: .title)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration)
        playURL = try c.decodeIfPresent(URL.self, forKey: .playURL)
        thumbnailURL = try c.decodeIfPresent(URL.self, forKey: .thumbnailURL)
    }

    init(
        id: String,
        mediaId: String,
        index: Int,
        title: String,
        duration: TimeInterval? = nil,
        playURL: URL? = nil,
        thumbnailURL: URL? = nil
    ) {
        self.id = id
        self.mediaId = mediaId
        self.index = index
        self.title = title
        self.duration = duration
        self.playURL = playURL
        self.thumbnailURL = thumbnailURL
    }
}

/// One chapter of a manga series.
struct Chapter: Codable, Hashable, Identifiable {
    var id: String
    var mediaId: String
    var index: Int
    var title: String
    var pageCount: Int?

    init(id: String, mediaId: String, index: Int, title: String, pageCount: Int? = nil) {
        self.id = id
        self.mediaId = mediaId
        self.index = index
        self.title = title
        self.pageCount = pageCount
    }
}

/// One page of a manga chapter. `imageURL` is resolved by the plugin;
/// the reader downloads it through `CacheManager`, never directly.
struct MangaPage: Codable, Hashable, Identifiable {
    var id: String
    var chapterId: String
    var index: Int
    var imageURL: URL

    // Plugin JSON uses imageUrl (see plugin-api.d.ts).
    enum CodingKeys: String, CodingKey {
        case id, chapterId, index
        case imageURL = "imageUrl"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        chapterId = try c.decode(String.self, forKey: .chapterId)
        index = try c.decode(Int.self, forKey: .index)
        imageURL = try c.decode(URL.self, forKey: .imageURL)
    }

    init(id: String, chapterId: String, index: Int, imageURL: URL) {
        self.id = id
        self.chapterId = chapterId
        self.index = index
        self.imageURL = imageURL
    }
}

/// A search hit. `score` is supplied by the plugin (higher = more relevant);
/// `SearchService` merges hits from all enabled plugins and sorts by it.
struct SearchResult: Codable, Hashable, Identifiable {
    var id: String { item.id + "@" + item.pluginId }
    var item: MediaItem
    var score: Double

    init(item: MediaItem, score: Double = 1.0) {
        self.item = item
        self.score = score
    }
}

// MARK: - Plugin manifest

/// Manifest that describes a plugin. A plugin is a folder (or a single
/// `.js` file plus this JSON) containing a `main` script that implements
/// the API declared in `Plugins/plugin-api.d.ts`.
///
/// v2 (idj1-compatible, re-implemented from the iDuanJu feature set —
/// see THIRD_PARTY_NOTICES.md, no upstream code copied):
///  - `pluginType`: one of video / shortdrama / comic / live / novel.
///  - `allowedDomains`: manifest-declared domains only. The host
///    refuses fetches to any other host, to raw IPs, or to intranet
///    addresses. Empty means "no network access at all".
///  - `sha256`: hex SHA-256 of the plugin source, verified on install.
///  - `ed25519Signature`: optional author signature (base64), verified
///    when present. Unsigned plugins install with a warning, never
///    silently as trusted.
///
/// Plugins must respect copyright and the terms of every site they touch.
/// The app ships with no real content sources — only the bundled sample
/// plugin, which returns placeholder manga pages (no video).
struct PluginManifest: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var version: String
    var author: String
    var description: String
    var license: String
    var main: String
    var kinds: [ContentKind]
    var homepage: URL?
    var minAppVersion: String
    // MARK: v2 — idj1-compatible fields (all optional for old manifests)
    var pluginType: PluginType
    var allowedDomains: [String]
    var sha256: String?
    var ed25519Signature: String?
    /// Which script contract this plugin speaks. `nil` (or "msp") is this
    /// app's own API (`search`/`list`/`episodes`/`playUrl` on globals);
    /// "iduanju" marks an i短剧 plugin (`export default { home, … }`),
    /// which runs on `IDuanJuRuntime` and is adapted by PluginManager.
    var engine: String?

    // Manifests written by hand often omit the defaulted fields.
    enum CodingKeys: String, CodingKey {
        case id, name, version, author, description, license, main, kinds, homepage, minAppVersion
        case pluginType, allowedDomains, sha256, ed25519Signature, engine
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decode(String.self, forKey: .version)
        author = try c.decode(String.self, forKey: .author)
        description = try c.decode(String.self, forKey: .description)
        license = try c.decodeIfPresent(String.self, forKey: .license) ?? "GPL-3.0"
        main = try c.decodeIfPresent(String.self, forKey: .main) ?? "main.js"
        kinds = try c.decodeIfPresent([ContentKind].self, forKey: .kinds) ?? [.video]
        homepage = try c.decodeIfPresent(URL.self, forKey: .homepage)
        minAppVersion = try c.decodeIfPresent(String.self, forKey: .minAppVersion) ?? "0.1.0"
        pluginType = try c.decodeIfPresent(PluginType.self, forKey: .pluginType)
            ?? (kinds.first.map { PluginType(kind: $0) } ?? .video)
        allowedDomains = try c.decodeIfPresent([String].self, forKey: .allowedDomains) ?? []
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        ed25519Signature = try c.decodeIfPresent(String.self, forKey: .ed25519Signature)
        engine = try c.decodeIfPresent(String.self, forKey: .engine)
    }

    init(
        id: String,
        name: String,
        version: String,
        author: String,
        description: String,
        license: String = "GPL-3.0",
        main: String = "main.js",
        kinds: [ContentKind] = [.video],
        homepage: URL? = nil,
        minAppVersion: String = "0.1.0",
        pluginType: PluginType? = nil,
        allowedDomains: [String] = [],
        sha256: String? = nil,
        ed25519Signature: String? = nil,
        engine: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.description = description
        self.license = license
        self.main = main
        self.kinds = kinds
        self.homepage = homepage
        self.minAppVersion = minAppVersion
        self.pluginType = pluginType ?? (kinds.first.map { PluginType(kind: $0) } ?? .video)
        self.allowedDomains = allowedDomains
        self.sha256 = sha256
        self.ed25519Signature = ed25519Signature
        self.engine = engine
    }
}

private extension PluginType {
    init(kind: ContentKind) {
        switch kind {
        case .video: self = .video
        case .shortDrama: self = .shortDrama
        case .manga: self = .comic
        case .live: self = .live
        case .novel: self = .novel
        }
    }
}

// MARK: - Live (M3U playlist + EPG)
//
// Shared by `M3UParser` (Plugins) and the Live tab (Views). A channel
// is just a named stream URL with a group and an optional logo — the
// app ships no channel list; users import their own M3U file.

/// One live channel from an M3U playlist.
struct LiveChannel: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var group: String?
    var streamURL: URL
    var logoURL: URL?
    var tvgId: String?

    init(id: String = UUID().uuidString, title: String, group: String? = nil, streamURL: URL, logoURL: URL? = nil, tvgId: String? = nil) {
        self.id = id
        self.title = title
        self.group = group
        self.streamURL = streamURL
        self.logoURL = logoURL
        self.tvgId = tvgId
    }
}

/// One EPG programme entry for a channel.
struct EPGProgram: Codable, Hashable, Identifiable {
    var id: String
    var channelId: String
    var title: String
    var start: Date
    var end: Date
    var description: String?

    var isNow: Bool { Date() >= start && Date() < end }

    init(id: String = UUID().uuidString, channelId: String, title: String, start: Date, end: Date, description: String? = nil) {
        self.id = id
        self.channelId = channelId
        self.title = title
        self.start = start
        self.end = end
        self.description = description
    }
}

// MARK: - Playback state (persisted by MediaStore)

/// Where the user stopped watching/reading, for "continue watching".
struct PlaybackProgress: Codable, Hashable {
    var mediaId: String
    var episodeId: String?
    var chapterId: String?
    var position: TimeInterval
    var pageIndex: Int
    var updatedAt: Date
    /// Total duration in seconds, when known — used for the resume
    /// progress bar. Defaulted so older saved progress still decodes.
    var duration: TimeInterval? = nil

    init(
        mediaId: String,
        episodeId: String? = nil,
        chapterId: String? = nil,
        position: TimeInterval = 0,
        pageIndex: Int = 0,
        updatedAt: Date = Date(),
        duration: TimeInterval? = nil
    ) {
        self.mediaId = mediaId
        self.episodeId = episodeId
        self.chapterId = chapterId
        self.position = position
        self.pageIndex = pageIndex
        self.updatedAt = updatedAt
        self.duration = duration
    }
}
