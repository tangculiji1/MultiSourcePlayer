// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation
import UIKit

// MARK: - Smart paste
//
// The add-plugin / add-source flows all start from something the user
// copied: a plugin `.js` link, a subscription JSON (or its URL), an
// M3U playlist, or a TVBox config. `SmartPaste` sniffs the text and
// tells the caller which one it is, so the view can route it to the
// right importer instead of asking the user to pick a format first.
//
// Privacy: the pasteboard is read ONLY when the user taps
// "从剪贴板粘贴". Nothing here reads it on appear, so iOS never shows
// a paste-permission prompt the user did not ask for. Detection is
// purely local (string checks + at most one base64 decode); the only
// network call is the optional HEAD check in `reachable(_:)`.

/// What a pasted string looks like. `.unknown` means "not recognised
/// as anything this app can import" — the caller then shows a hint
/// instead of guessing.
enum PasteKind: Equatable {
    /// `https://…/*.js` — a plugin source file.
    case pluginJSURL(URL)
    /// `https://…/subscription.json` — an i短剧 subscription document.
    case iduanjuSubscriptionURL(URL)
    /// Any other `https://…/*.json` link — a subscription document in
    /// the plugin view, a TVBox config link in the sources view.
    case jsonURL(URL)
    /// `https://…/*.m3u` or `*.m3u8` — a live playlist link.
    case m3uURL(URL)
    /// Any other http(s) link: a plugin JS link without an extension,
    /// or a single MacCMS API address, depending on the view.
    case httpURL(URL)
    /// A whole JSON document: `{"plugins": […]}` subscription, a TVBox
    /// config (`{"sites": […]}`), or an M3U playlist pasted as text.
    case subscriptionJSON
    case tvBoxConfig
    case m3uText
    case unknown
}

enum SmartPaste {
    /// Classify pasted text without fetching anything.
    static func detect(_ raw: String) -> PasteKind {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unknown }

        // M3U playlist pasted as text.
        if text.hasPrefix("#EXTM3U") { return .m3uText }

        // Whole JSON document.
        if text.hasPrefix("{") || text.hasPrefix("[") {
            if let data = text.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if json["sites"] != nil { return .tvBoxConfig }
                if json["plugins"] != nil { return .subscriptionJSON }
            }
            return .unknown
        }

        // Base64 share text (TVBox configs are often shared this way:
        // base64 of a JSON document starting with `{"sites":…}`).
        if text.hasPrefix("eyJ"),
           let data = Data(base64Encoded: text),
           let decoded = String(data: data, encoding: .utf8),
           decoded.contains("\"sites\"") {
            return .tvBoxConfig
        }
        // TVBox share text that is already plain JSON-ish.
        if text.contains("\"sites\"") { return .tvBoxConfig }

        // A single link.
        if let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            let path = url.path.lowercased()
            if path.hasSuffix(".js") { return .pluginJSURL(url) }
            if path.hasSuffix(".m3u") || path.hasSuffix(".m3u8") { return .m3uURL(url) }
            if path.hasSuffix(".json") {
                if url.lastPathComponent.lowercased() == "subscription.json" {
                    return .iduanjuSubscriptionURL(url)
                }
                return .jsonURL(url)
            }
            return .httpURL(url)
        }

        return .unknown
    }

    /// Read the clipboard. Call only from an explicit user tap.
    static func clipboardText() -> String? {
        UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One-line hint shown on the smart-paste button for a detected kind.
    static func label(for kind: PasteKind) -> String {
        switch kind {
        case .pluginJSURL:
            return "剪贴板里有一个插件链接（.js）"
        case .iduanjuSubscriptionURL:
            return "剪贴板里有一个 i短剧 插件订阅链接"
        case .jsonURL:
            return "剪贴板里有一个 JSON 链接"
        case .m3uURL:
            return "剪贴板里有一个 M3U 直播列表链接"
        case .httpURL:
            return "剪贴板里有一个链接"
        case .subscriptionJSON:
            return "剪贴板里有一份订阅 JSON"
        case .tvBoxConfig:
            return "剪贴板里有一份 TVBox 配置"
        case .m3uText:
            return "剪贴板里有一份 M3U 直播列表"
        case .unknown:
            return "剪贴板里没有可识别的内容"
        }
    }

    /// HEAD request: does this URL answer at all, before a full
    /// install/download is attempted? A 405 counts as reachable — the
    /// server is alive, it just does not implement HEAD. Anything else
    /// outside 2xx/3xx (dead host, 404, 5xx) counts as unreachable so
    /// the user gets a fast, specific error instead of a hanging
    /// install.
    static func reachable(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<400).contains(http.statusCode) || http.statusCode == 405
        } catch {
            return false
        }
    }
}
