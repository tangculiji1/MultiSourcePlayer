// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Plugin subscription import

/// A subscription file: a JSON list of plugin manifests.
///
/// Shape: `{"plugins": [ {PluginManifest}, … ]}`.
///
/// A subscription carries manifests only — never plugin source. After
/// import the user still installs each plugin's `.js` from a file or
/// URL, as today. The app never fetches a subscription URL: the user
/// pastes the JSON text or picks a local `.json` file, so no
/// subscription URL field exists anywhere in the app.
struct PluginSubscriptionList: Decodable {
    var plugins: [PluginManifest]
}

enum PluginSubscription {
    /// Decode and validate a subscription JSON document.
    /// - Throws: `.badJSON` when the JSON is malformed, the list is
    ///   empty, any id is empty, or two manifests share an id.
    static func importFromJSON(_ data: Data) throws -> [PluginManifest] {
        let list: PluginSubscriptionList
        do {
            list = try JSONDecoder().decode(PluginSubscriptionList.self, from: data)
        } catch {
            throw PluginError.badJSON("订阅 JSON 无法解析：\(error.localizedDescription)")
        }
        try validate(list.plugins)
        return list.plugins
    }

    /// Same as `importFromJSON`, from pasted text.
    static func importFromPaste(_ text: String) throws -> [PluginManifest] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            throw PluginError.badJSON("粘贴的订阅内容为空。")
        }
        return try importFromJSON(data)
    }

    private static func validate(_ manifests: [PluginManifest]) throws {
        guard !manifests.isEmpty else {
            throw PluginError.badJSON("订阅中没有插件。")
        }
        var seen = Set<String>()
        for manifest in manifests {
            let id = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                throw PluginError.badJSON("订阅中存在 id 为空的插件。")
            }
            guard seen.insert(id).inserted else {
                throw PluginError.badJSON("订阅中有重复的插件 id：\(id)")
            }
        }
    }
}

// MARK: - Domain allow-list

/// Checks a URL against a plugin manifest's `allowedDomains`.
///
/// Rules:
///  - Empty allow-list means no network access at all.
///  - A host matches when it equals a listed domain or is a subdomain
///    of one. The match is on dot boundaries, so `evil-example.com`
///    does NOT match `example.com`, but `api.example.com` does.
///  - IP literals (v4/v6) and private/intranet hosts are always
///    rejected, even if listed: 10/8, 172.16/12, 192.168/16, 127/8,
///    169.254/16, ::1, fe80::/10, and `localhost`.
enum DomainAllowlist {
    static func isAllowed(url: URL, allowedDomains: [String]) -> Bool {
        guard !allowedDomains.isEmpty else { return false }
        guard let rawHost = url.host, !rawHost.isEmpty else { return false }
        let host = rawHost.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !host.isEmpty else { return false }
        if isIPLiteral(host) || isPrivateHost(host) { return false }
        for entry in allowedDomains {
            let domain = entry.lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !domain.isEmpty else { continue }
            if host == domain || host.hasSuffix("." + domain) { return true }
        }
        return false
    }

    // MARK: - Helpers

    private static func isIPLiteral(_ host: String) -> Bool {
        if host.contains(":") { return true } // IPv6 (URL.host strips brackets)
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy(\.isNumber) && (Int(part) ?? 256) <= 255
        }
    }

    private static func ipv4Octets(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let value = Int(part), value <= 255 else {
                return nil
            }
            octets.append(value)
        }
        return octets
    }

    private static func isPrivateHost(_ host: String) -> Bool {
        if host == "localhost" { return true }
        if let octets = ipv4Octets(host) {
            if octets[0] == 10 { return true } // 10/8
            if octets[0] == 172 && (16...31).contains(octets[1]) { return true } // 172.16/12
            if octets[0] == 192 && octets[1] == 168 { return true } // 192.168/16
            if octets[0] == 127 { return true } // 127/8 loopback
            if octets[0] == 169 && octets[1] == 254 { return true } // 169.254/16 link-local
            return false
        }
        // IPv6: ::1 loopback, fe80::/10 link-local (fe8/fe9/fea/feb…).
        if host == "::1" { return true }
        if host.hasPrefix("fe8") || host.hasPrefix("fe9")
            || host.hasPrefix("fea") || host.hasPrefix("feb") { return true }
        return false
    }
}

// MARK: - Plugin signature status

/// What the host can say about a plugin manifest's Ed25519 signature.
///
/// Full Ed25519 verification is deliberately NOT faked here: the
/// manifest schema carries no author public key, so a signature
/// present in the manifest cannot be verified against anything. A
/// signed plugin therefore reports `.unverified` with the reason
/// below until the schema gains a key (or a key registry) to check
/// against. Unsigned plugins install with a warning, never silently
/// as trusted.
enum PluginSignature {
    case unsigned
    case unverified(reason: String)
    case verified

    static func signatureStatus(for manifest: PluginManifest) -> PluginSignature {
        guard manifest.ed25519Signature != nil else { return .unsigned }
        return .unverified(reason: "需要作者公钥：manifest 未提供验证密钥，无法验证签名")
    }
}

// MARK: - Imported M3U channel store

/// Persists channels imported from a user-supplied M3U file as JSON
/// under Application Support/LiveChannels/m3u.json. The Live tab
/// loads from this same location.
enum M3UChannelStore {
    static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base
            .appendingPathComponent("LiveChannels", isDirectory: true)
            .appendingPathComponent("m3u.json")
    }

    static func save(_ channels: [LiveChannel]) throws {
        let url = defaultURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(channels)
        try data.write(to: url, options: [.atomic])
    }

    static func load() -> [LiveChannel] {
        guard let data = try? Data(contentsOf: defaultURL()) else { return [] }
        return (try? JSONDecoder().decode([LiveChannel].self, from: data)) ?? []
    }
}
