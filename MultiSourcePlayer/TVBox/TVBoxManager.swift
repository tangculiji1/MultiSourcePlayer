// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - TVBox manager

/// Owns the user's TVBox-compatible source configs, persisted as JSON
/// in Application Support/TVBox/configs.json. Starts empty — no
/// configs are bundled, and none are fetched from anywhere.
@MainActor
final class TVBoxManager: ObservableObject {
    @Published private(set) var configs: [TVBoxConfig] = []

    private let storeURL: URL
    private let fileManager = FileManager.default
    private let decoder = JSONDecoder()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    nonisolated static func defaultStoreURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("TVBox", isDirectory: true)
            .appendingPathComponent("configs.json")
    }

    init(storeURL: URL = TVBoxManager.defaultStoreURL()) {
        self.storeURL = storeURL
        load()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let saved = try? decoder.decode([TVBoxConfig].self, from: data) else {
            configs = []
            return
        }
        configs = saved
    }

    private func save() {
        guard let data = try? encoder.encode(configs) else { return }
        try? fileManager.createDirectory(
            at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storeURL, options: [.atomic])
    }

    // MARK: - CRUD

    func add(_ config: TVBoxConfig) {
        if let index = configs.firstIndex(where: { $0.id == config.id }) {
            configs[index] = config
        } else {
            configs.append(config)
        }
        save()
    }

    func update(_ config: TVBoxConfig) {
        guard let index = configs.firstIndex(where: { $0.id == config.id }) else { return }
        configs[index] = config
        save()
    }

    func remove(_ config: TVBoxConfig) {
        configs.removeAll { $0.id == config.id }
        save()
    }

    func setEnabled(_ config: TVBoxConfig, enabled: Bool) {
        guard let index = configs.firstIndex(where: { $0.id == config.id }) else { return }
        configs[index].isEnabled = enabled
        save()
    }

    // MARK: - Speed test

    /// Measure a HEAD request to the config's API URL (10 s timeout).
    /// Returns the round-trip time in milliseconds, or nil on failure.
    /// A successful result is stored on the config (latency + timestamp)
    /// and persisted; a failure leaves the previous result untouched.
    func speedTest(_ config: TVBoxConfig) async -> Double? {
        var request = URLRequest(url: config.apiURL, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        let start = Date()
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard response is HTTPURLResponse else { return nil }
            let ms = Date().timeIntervalSince(start) * 1000
            var updated = config
            updated.lastLatencyMs = ms
            updated.lastTestedAt = Date()
            update(updated)
            return ms
        } catch {
            return nil
        }
    }

    /// Speed-test every config, one at a time.
    func speedTestAll() async {
        for config in configs {
            _ = await speedTest(config)
        }
    }
}

// MARK: - Site model + import

/// One cinema site parsed out of a TVBox config (`sites[i]`).
struct TVBoxSite: Hashable {
    var name: String
    var api: URL
    var searchable: Bool
    var ext: String?

    var host: String { api.host ?? api.absoluteString }
}

/// What a YingXia-style `tvbox.json` holds: its type-3 JS video sites,
/// plus counts of the parts this app cannot run (custom-scheme lives
/// and the music section, both JS-driven).
struct YingXiaSites {
    var jsSites: [TVBoxSite]
    var liveCount: Int
    var hasMusic: Bool
}

/// Result of importing a YingXia `tvbox.json`: the JS sites that were
/// added or already present, and how many live/music parts were seen
/// but not imported (they need runtimes this app does not have).
struct YingXiaImportResult {
    var addedJSSites: [String] = []
    var skippedJSSites: [String] = []
    var liveCount: Int = 0
    var hasMusic: Bool = false
}

/// The YingXia TVBox config the app suggests in 来源管理 → 推荐源.
/// Only this URL is stored; the document is fetched fresh on every
/// import, so it follows the publisher, and no remote JS is ever
/// downloaded or bundled — only the sites' names and JS URLs are kept.
enum RecommendedYingXiaSource {
    static let name = "映匣视频源"
    static let url = URL(string: "https://bright-harbor.pages.dev/v1/tvbox.json")!
}

enum TVBoxImportError: LocalizedError {
    case empty
    case noSites(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "内容是空的。"
        case .noSites(let detail):
            return detail.isEmpty ? "配置里没有可用的影视站点。" : detail
        }
    }
}

/// Parses the many shapes a TVBox config is shared in: a full config
/// JSON (`{"sites":[…]}`), a bare `sites` array, a single site object,
/// a `{"urls":[…]}` shortcut list, a base64 blob of any of those, or a
/// plain CMS API URL. Sideline entries (`type` other than 0/1, or no
/// `api`) are dropped — this app only speaks the MacCMS JSON API.
enum TVBoxConfigParser {
    static func sites(from raw: String) throws -> [TVBoxSite] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TVBoxImportError.empty }

        // Share text often carries a ";md5;" / ";key;" tail after the URL.
        if let semi = text.firstIndex(of: ";") {
            let head = String(text[text.startIndex..<semi])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if head.lowercased().hasPrefix("http") { text = head }
        }

        if let decoded = base64Decoded(text) { text = decoded }

        // A single API URL pasted on its own.
        if !text.hasPrefix("{"), !text.hasPrefix("["),
           let url = normalizedURL(text), isHTTP(url) {
            return [TVBoxSite(name: url.host ?? "自定义站点", api: url, searchable: true, ext: nil)]
        }

        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            throw TVBoxImportError.noSites("不是可识别的 JSON 或链接。")
        }

        let found = sites(fromJSON: object)
        guard !found.isEmpty else {
            throw TVBoxImportError.noSites("解析到 JSON，但其中没有 type 为 0/1 的影视站点。")
        }
        return deduped(found)
    }

    // MARK: JSON shapes

    private static func sites(fromJSON object: Any) -> [TVBoxSite] {
        if let dict = object as? [String: Any] {
            if let arr = dict["sites"] as? [[String: Any]] {
                return arr.compactMap(site(from:))
            }
            if let arr = dict["urls"] as? [[String: Any]] {
                return arr.compactMap(shortcutSite(from:))
            }
            if dict["api"] != nil || dict["url"] != nil {
                return [site(from: dict)].compactMap { $0 }
            }
            if let list = dict["list"] as? [[String: Any]] {
                return list.compactMap(site(from:))
            }
        }
        if let arr = object as? [[String: Any]] {
            return arr.compactMap(site(from:))
        }
        return []
    }

    private static func shortcutSite(from dict: [String: Any]) -> TVBoxSite? {
        let apiString = (dict["url"] as? String) ?? (dict["api"] as? String) ?? ""
        guard let url = normalizedURL(apiString), isHTTP(url) else { return nil }
        let name = (dict["name"] as? String) ?? (dict["key"] as? String) ?? (url.host ?? "站点")
        return TVBoxSite(name: name, api: url, searchable: true, ext: nil)
    }

    private static func site(from dict: [String: Any]) -> TVBoxSite? {
        let apiString = (dict["api"] as? String) ?? ""
        guard let url = normalizedURL(apiString), isHTTP(url) else { return nil }
        // type 0 / 1 are MacCMS cinema sites; 3 and 4 are live/misc.
        if let type = (dict["type"] as? NSNumber)?.intValue, !(type == 0 || type == 1) {
            return nil
        }
        let name = (dict["name"] as? String) ?? (dict["key"] as? String) ?? (url.host ?? "站点")
        let searchable = ((dict["searchable"] as? NSNumber)?.intValue ?? 1) != 0
        var ext: String?
        if let extString = dict["ext"] as? String {
            ext = extString.isEmpty ? nil : extString
        } else if let extObject = dict["ext"],
                  let data = try? JSONSafety.jsonData(from: extObject, options: [.fragmentsAllowed]),
                  let json = String(data: data, encoding: .utf8) {
            ext = json
        }
        return TVBoxSite(name: name, api: url, searchable: searchable, ext: ext)
    }

    /// Parse a YingXia-style config document (`tvbox.json`): its
    /// `sites` are type-3 JS sources (remote `.js` files), not MacCMS
    /// sites. Returns those sites plus how many `lives` entries and
    /// whether a music section exists — both are custom-scheme /
    /// JS-driven and are counted here, not imported.
    static func yingXiaSites(from data: Data) throws -> YingXiaSites {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw TVBoxImportError.noSites("不是可识别的 JSON。")
        }
        var jsSites: [TVBoxSite] = []
        if let arr = dict["sites"] as? [[String: Any]] {
            for entry in arr {
                guard let type = (entry["type"] as? NSNumber)?.intValue, type == 3,
                      let apiString = entry["api"] as? String,
                      let url = normalizedURL(apiString), isHTTP(url) else { continue }
                let name = (entry["name"] as? String) ?? (entry["key"] as? String) ?? (url.host ?? "JS 源")
                jsSites.append(TVBoxSite(name: name, api: url, searchable: false, ext: extString(from: entry)))
            }
        }
        let liveCount = (dict["lives"] as? [Any])?.count ?? 0
        let hasMusic = dict["yingxiaMusic"] is [String: Any]
        guard !jsSites.isEmpty else {
            throw TVBoxImportError.noSites("这份配置里没有 type-3 JS 站点。")
        }
        return YingXiaSites(jsSites: jsSites, liveCount: liveCount, hasMusic: hasMusic)
    }

    /// The `ext` field of one `sites` entry, kept as a string like
    /// `site(from:)` does.
    private static func extString(from dict: [String: Any]) -> String? {
        if let extString = dict["ext"] as? String {
            return extString.isEmpty ? nil : extString
        }
        if let extObject = dict["ext"],
           let data = try? JSONSafety.jsonData(from: extObject, options: [.fragmentsAllowed]),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        return nil
    }

    private static func deduped(_ sites: [TVBoxSite]) -> [TVBoxSite] {
        var seen = Set<String>()
        return sites.filter { seen.insert($0.api.absoluteString.lowercased()).inserted }
    }

    // MARK: Helpers

    /// Base64 payloads are common in shared configs: decode once when the
    /// blob looks like base64 and yields JSON or a URL.
    private static func base64Decoded(_ text: String) -> String? {
        let compact = text.filter { !$0.isWhitespace }
        guard compact.count > 32, compact.allSatisfy({ $0.isLetter || $0.isNumber || "+/=".contains($0) }),
              let data = Data(base64Encoded: compact),
              let decoded = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
                || trimmed.lowercased().hasPrefix("http") else { return nil }
        return trimmed
    }

    static func normalizedURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        if trimmed.contains("://") { return nil }
        return URL(string: "https://" + trimmed)
    }

    static func isHTTP(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && url.host != nil
    }
}

// MARK: - Import into the manager

extension TVBoxManager {
    /// Import any shared config text. Existing sites with the same API
    /// are skipped, so re-importing the same list is harmless.
    /// Returns how many sources were added.
    @discardableResult
    func importSites(text: String) throws -> Int {
        do {
            let sites = try TVBoxConfigParser.sites(from: text)
            return addSites(sites)
        } catch let error as TVBoxImportError {
            // A config with only type-3 JS sites (e.g. 映匣's tvbox.json)
            // has nothing the MacCMS path can use — but its sites are
            // still worth listing as `.js` configs, with an honest
            // "暂不支持播放" label in the list, instead of failing.
            if case .noSites = error,
               let data = text.data(using: .utf8),
               let parsed = try? TVBoxConfigParser.yingXiaSites(from: data),
               !parsed.jsSites.isEmpty {
                return addSites(parsed.jsSites, kind: .js)
            }
            throw error
        }
    }

    /// Import a YingXia `tvbox.json` from its URL: fetch, parse, store
    /// the type-3 sites as `.js` configs. Lives and music are counted
    /// in the result but not imported — they use custom URL schemes
    /// and JS runtimes this app does not have.
    @discardableResult
    func importYingXiaConfig(from url: URL) async throws -> YingXiaImportResult {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(TVBoxCMSClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw TVBoxImportError.noSites("订阅地址返回 HTTP \(http.statusCode)。")
        }
        return try importYingXiaConfig(data: data)
    }

    /// Same, from already-fetched bytes.
    @discardableResult
    func importYingXiaConfig(data: Data) throws -> YingXiaImportResult {
        let parsed = try TVBoxConfigParser.yingXiaSites(from: data)
        var result = YingXiaImportResult(liveCount: parsed.liveCount, hasMusic: parsed.hasMusic)
        for site in parsed.jsSites {
            let exists = configs.contains {
                $0.apiURL.absoluteString.lowercased() == site.api.absoluteString.lowercased()
            }
            if exists {
                result.skippedJSSites.append(site.name)
                continue
            }
            add(TVBoxConfig(name: site.name, kind: .js, apiURL: site.api, ext: site.ext))
            result.addedJSSites.append(site.name)
        }
        return result
    }

    /// Fetch a config share link, then import it. Base64 payloads are
    /// handled by the parser.
    @discardableResult
    func importSites(from url: URL) async throws -> Int {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(TVBoxCMSClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw TVBoxImportError.noSites("订阅地址返回 HTTP \(http.statusCode)。")
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw TVBoxImportError.noSites("订阅内容不是文本。")
        }
        return try importSites(text: text)
    }

    @discardableResult
    func addSites(_ sites: [TVBoxSite], kind: TVBoxSourceKind = .cms) -> Int {
        var added = 0
        for site in sites {
            let existing = configs.contains { config in
                config.apiURL.absoluteString.lowercased() == site.api.absoluteString.lowercased()
            }
            if existing { continue }
            add(TVBoxConfig(name: site.name, kind: kind, apiURL: site.api, ext: site.ext))
            added += 1
        }
        return added
    }

    func removeAll() {
        configs.removeAll()
        save()
    }
}

// MARK: - MacCMS client

/// Speaks the MacCMS / 苹果CMS JSON API that every TVBox cinema site
/// exposes: `?ac=list`, `?ac=detail&t=`, `?ac=detail&wd=`, `?ac=detail&ids=`.
/// Only direct http(s) play links are kept — magnet/ed2k lines, page
/// links that need a site-specific parser, and JS plugins are skipped.
enum TVBoxCMSClient {
    /// Many sites gate on the TVBox UA; okhttp is the safest default.
    static let userAgent = "okhttp/3.12.0"

    enum Failure: LocalizedError {
        case badStatus(Int)
        case notJSON

        var errorDescription: String? {
            switch self {
            case .badStatus(let code): return "HTTP \(code)"
            case .notJSON: return "返回的不是 JSON"
            }
        }
    }

    // MARK: Search

    static func search(site: TVBoxSite, query: String, configId: String) async -> [MediaItem] {
        let modes: [[String: String]] = [
            ["ac": "detail", "wd": query],
            ["wd": query],
            ["ac": "videolist", "wd": query],
            ["ac": "list", "wd": query],
        ]
        for mode in modes {
            guard let url = endpoint(site.api, extra: mode),
                  let object = try? await fetchJSON(url) else { continue }
            let items = mediaItems(from: object, configId: configId, limit: 40)
            if !items.isEmpty { return items }
        }
        return []
    }

    // MARK: Latest (browse without a query)

    static func latest(site: TVBoxSite, configId: String, limit: Int = 24) async -> [MediaItem] {
        for mode in [["ac": "detail", "pg": "1"], ["ac": "videolist", "pg": "1"]] {
            guard let url = endpoint(site.api, extra: mode),
                  let object = try? await fetchJSON(url) else { continue }
            let items = mediaItems(from: object, configId: configId, limit: limit)
            if !items.isEmpty { return items }
        }
        return []
    }

    // MARK: Detail → episodes

    static func episodes(site: TVBoxSite, vodId: String, configId: String) async -> [Episode] {
        guard let url = endpoint(site.api, extra: ["ac": "detail", "ids": vodId]),
              let object = try? await fetchJSON(url),
              let vod = itemDicts(from: object).first else { return [] }

        let paths = splitList(string(vod["vod_play_url"]))
        var episodes: [Episode] = []
        for (lineIndex, line) in paths.enumerated() {
            for segment in line.components(separatedBy: "#") {
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let bits = trimmed.components(separatedBy: "$")
                guard bits.count >= 2 else { continue }
                let name = bits[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let link = bits[1...].joined(separator: "$").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let playURL = TVBoxConfigParser.normalizedURL(link),
                      TVBoxConfigParser.isHTTP(playURL) else { continue }
                let index = episodes.count
                episodes.append(Episode(
                    id: "\(vodId)#\(lineIndex)#\(index)",
                    mediaId: vodId,
                    index: index,
                    title: name.isEmpty ? "第 \(index + 1) 集" : name,
                    playURL: playURL
                ))
            }
        }
        return episodes
    }

    // MARK: HTTP

    static func endpoint(_ api: URL, extra: [String: String]) -> URL? {
        guard var components = URLComponents(url: api, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems ?? []
        for (key, value) in extra {
            items.removeAll { $0.name == key }
            items.append(URLQueryItem(name: key, value: value))
        }
        components.queryItems = items
        return components.url
    }

    static func fetchJSON(_ url: URL) async throws -> Any {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw Failure.badStatus(http.statusCode)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            throw Failure.notJSON
        }
        return object
    }

    // MARK: Mapping

    static func itemDicts(from object: Any) -> [[String: Any]] {
        if let dict = object as? [String: Any] {
            if let list = dict["list"] as? [[String: Any]] { return list }
            if let data = dict["data"] as? [String: Any],
               let list = data["list"] as? [[String: Any]] { return list }
        }
        if let list = object as? [[String: Any]] { return list }
        return []
    }

    static func mediaItems(from object: Any, configId: String, limit: Int) -> [MediaItem] {
        var out: [MediaItem] = []
        for vod in itemDicts(from: object) {
            guard out.count < limit, let item = mediaItem(from: vod, configId: configId) else { continue }
            out.append(item)
        }
        return out
    }

    static func mediaItem(from vod: [String: Any], configId: String) -> MediaItem? {
        guard let vodId = string(vod["vod_id"]), !vodId.isEmpty,
              let title = string(vod["vod_name"]), !title.isEmpty else { return nil }

        var cover: URL?
        if let pic = string(vod["vod_pic"]), !pic.isEmpty {
            cover = TVBoxConfigParser.normalizedURL(pic)
        }

        var tags: [String] = []
        for key in ["vod_class", "vod_area", "vod_lang", "vod_year"] {
            if let value = string(vod[key]), !value.isEmpty, !tags.contains(value) {
                tags.append(value)
            }
        }

        let summary = string(vod["vod_content"]).map(stripHTML)
        let rating = double(vod["vod_score"])
        let episodeCount = int(vod["vod_total"])
            ?? string(vod["vod_remarks"]).flatMap(firstInteger)

        return MediaItem(
            id: vodId,
            pluginId: "tvbox:\(configId)",
            kind: .video,
            title: title,
            author: string(vod["vod_director"]),
            coverURL: cover,
            description: summary?.isEmpty == false ? summary : nil,
            tags: tags,
            rating: rating,
            episodeCount: episodeCount,
            updatedAt: date(string(vod["vod_time"]))
        )
    }

    // MARK: Small conversions

    static func string(_ value: Any?) -> String? {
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

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        default: return nil
        }
    }

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text)
        default: return nil
        }
    }

    static func splitList(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw.components(separatedBy: "$$$")
    }

    static func stripHTML(_ raw: String) -> String {
        var out = ""
        var inside = false
        for character in raw {
            if character == "<" { inside = true; continue }
            if character == ">" { inside = false; continue }
            if !inside { out.append(character) }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func firstInteger(_ raw: String) -> Int? {
        var digits = ""
        for character in raw {
            if character.isNumber { digits.append(character) }
            else if !digits.isEmpty { break }
        }
        return Int(digits)
    }

    static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let date = formatter.date(from: raw) { return date }
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }
}
