// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Live store
//
// Channels come from the user's own M3U file (parsed by `M3UParser`,
// persisted by `M3UChannelStore` — both supplied by the plugin/source
// module). The app ships no channel list and no EPG data.
// `LiveChannel` and `EPGProgram` are defined in Models.swift and are
// not redefined here.

@MainActor
final class LiveStore: ObservableObject {
    @Published private(set) var channels: [LiveChannel] = []
    @Published var favoriteIds: Set<String> = []

    static let favoritesKey = "liveFavorites.v1"

    init() {
        loadFavorites()
        reload()
    }

    /// Re-read channels from the M3U channel store.
    func reload() {
        channels = M3UChannelStore.load()
    }

    /// Import channels from M3U text: parse, persist, reload.
    func importM3U(text: String) {
        let parsed = M3UParser.parse(text)
        guard !parsed.isEmpty else { return }
        try? M3UChannelStore.save(parsed)
        reload()
    }

    func addChannel(_ channel: LiveChannel) {
        guard !channels.contains(where: { $0.id == channel.id }) else { return }
        channels.append(channel)
        try? M3UChannelStore.save(channels)
    }

    func removeChannel(_ channel: LiveChannel) {
        channels.removeAll { $0.id == channel.id }
        favoriteIds.remove(channel.id)
        saveFavorites()
        try? M3UChannelStore.save(channels)
    }

    func toggleFavorite(_ channel: LiveChannel) {
        if favoriteIds.contains(channel.id) {
            favoriteIds.remove(channel.id)
        } else {
            favoriteIds.insert(channel.id)
        }
        saveFavorites()
    }

    func isFavorite(_ channel: LiveChannel) -> Bool {
        favoriteIds.contains(channel.id)
    }

    func channels(inGroup group: String?) -> [LiveChannel] {
        guard let group else { return channels }
        return channels.filter { $0.group == group }
    }

    var groups: [String] {
        var seen: [String] = []
        for channel in channels {
            if let group = channel.group, !seen.contains(group) {
                seen.append(group)
            }
        }
        return seen.sorted()
    }

    var favoriteChannels: [LiveChannel] {
        channels.filter { favoriteIds.contains($0.id) }
    }

    // MARK: - Favorites persistence

    private func loadFavorites() {
        guard let data = UserDefaults.standard.data(forKey: Self.favoritesKey),
              let saved = try? JSONDecoder().decode(Set<String>.self, from: data) else {
            favoriteIds = []
            return
        }
        favoriteIds = saved
    }

    private func saveFavorites() {
        guard let data = try? JSONEncoder().encode(favoriteIds) else { return }
        UserDefaults.standard.set(data, forKey: Self.favoritesKey)
    }
}

// MARK: - EPG store
//
// No EPG data is bundled. Programme data comes from the user's own
// XMLTV file (or their M3U source); `parseXMLTV` parses it
// best-effort and returns [] on any failure. `programs(for:)` returns
// [] until the caller supplies parsed XMLTV data — see LiveView,
// which currently shows "暂无节目单" when no EPG has been imported.

struct EPGStore {
    static func programs(for channel: LiveChannel) -> [EPGProgram] {
        // No bundled EPG. Callers that have imported XMLTV should use
        // `parseXMLTV` and filter by channel id / tvg-id themselves.
        []
    }

    /// Parse an XMLTV document (`<programme channel start stop>`
    /// with `<title>` children) into programmes. Start/stop use the
    /// XMLTV format `yyyyMMddHHmmss Z`. Best-effort: malformed entries
    /// are skipped, and any parse failure returns [].
    static func parseXMLTV(_ data: Data) -> [EPGProgram] {
        let parser = XMLTVParser()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        guard xmlParser.parse() else { return [] }
        return parser.programs
    }
}

private final class XMLTVParser: NSObject, XMLParserDelegate {
    private(set) var programs: [EPGProgram] = []

    private var currentChannel: String?
    private var currentStart: Date?
    private var currentEnd: Date?
    private var currentTitle = ""
    private var currentDescription = ""
    private var currentElement: String?
    private var currentText = ""

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMddHHmmss Z"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "programme":
            currentChannel = attributeDict["channel"]
            currentStart = attributeDict["start"].flatMap { Self.dateFormatter.date(from: $0) }
            currentEnd = attributeDict["stop"].flatMap { Self.dateFormatter.date(from: $0) }
            currentTitle = ""
            currentDescription = ""
            currentElement = nil
        case "title", "desc":
            currentElement = elementName
            currentText = ""
        default:
            currentElement = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentElement != nil else { return }
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "title":
            currentTitle = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            currentElement = nil
        case "desc":
            currentDescription = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            currentElement = nil
        case "programme":
            if let channel = currentChannel, let start = currentStart, let end = currentEnd,
               !currentTitle.isEmpty, end > start {
                programs.append(EPGProgram(
                    channelId: channel,
                    title: currentTitle,
                    start: start,
                    end: end,
                    description: currentDescription.isEmpty ? nil : currentDescription
                ))
            }
            currentChannel = nil
            currentStart = nil
            currentEnd = nil
        default:
            break
        }
    }
}
