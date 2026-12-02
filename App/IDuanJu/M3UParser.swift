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

// MARK: - M3U playlist parser

/// Parses an M3U playlist (typically `#EXTM3U` + `#EXTINF` entries)
/// into `LiveChannel`s.
///
/// An entry looks like (fictional example — format documentation only):
///
///     #EXTINF:-1 tvg-id="demo1" tvg-logo="https://example.com/logo.png" group-title="示例分组",示例频道
///     https://example.com/demo1.m3u8
///
///  - Attributes parsed from the `#EXTINF` line: `tvg-id`, `tvg-name`,
///    `tvg-logo`, `group-title`. The display title is the text after
///    the first comma (falling back to `tvg-name`).
///  - The next non-`#`, non-empty line is the stream URL.
///  - Entries with an invalid or empty URL are skipped.
///  - Channels are de-duplicated by stream URL (first wins).
///
/// The app ships no playlist; users import their own M3U file.
enum M3UParser {
    static func parse(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var seenURLs = Set<String>()
        // A pending entry: its attributes/title, waiting for the URL line.
        var pending: (attributes: [String: String], title: String)?

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#EXTINF:") {
                pending = parseEXTINF(line)
                continue
            }
            if line.hasPrefix("#") {
                continue // #EXTM3U header and other directives.
            }
            // A URL line: it belongs to the pending #EXTINF entry.
            guard let entry = pending else { continue }
            pending = nil
            guard let url = URL(string: line),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  url.host != nil else {
                continue // Skip entries with invalid/empty URLs.
            }
            guard seenURLs.insert(url.absoluteString).inserted else { continue }
            let attributes = entry.attributes
            let title = entry.title.isEmpty
                ? (attributes["tvg-name"] ?? url.lastPathComponent)
                : entry.title
            let logoURL = attributes["tvg-logo"].flatMap { URL(string: $0) }
            channels.append(LiveChannel(
                title: title,
                group: attributes["group-title"],
                streamURL: url,
                logoURL: logoURL,
                tvgId: attributes["tvg-id"]
            ))
        }
        return channels
    }

    static func parse(data: Data) -> [LiveChannel] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return parse(text)
    }

    // MARK: - Helpers

    /// Split an `#EXTINF:` line into its `key="value"` attributes and
    /// the display title after the first comma.
    private static func parseEXTINF(_ line: String) -> (attributes: [String: String], title: String) {
        // Drop the "#EXTINF:" prefix; what remains is `-1 <attrs>,<title>`.
        let body = String(line.dropFirst("#EXTINF:".count))
        let commaIndex = body.firstIndex(of: ",")
        let head = commaIndex.map { String(body[..<$0]) } ?? body
        let title = commaIndex.map { String(body[body.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
        var attributes: [String: String] = [:]
        // key="value" pairs; attribute names are case-insensitive in
        // practice, so normalise them to lower case.
        let pattern = #"([A-Za-z0-9_-]+)="([^"]*)""#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(head.startIndex..., in: head)
            for match in regex.matches(in: head, range: range) {
                guard match.numberOfRanges == 3,
                      let keyRange = Range(match.range(at: 1), in: head),
                      let valueRange = Range(match.range(at: 2), in: head) else { continue }
                attributes[String(head[keyRange]).lowercased()] = String(head[valueRange])
            }
        }
        return (attributes, title)
    }
}
