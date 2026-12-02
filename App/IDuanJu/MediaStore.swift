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

// MARK: - Media store
//
// Persistence is deliberately simple and dependency-free: favorites,
// history and playback progress are Codable values stored as JSON in
// Application Support, keyed by media id. This keeps the store usable
// in unit tests and in the SwiftUI previews without a SwiftData stack.
//
// If you prefer SwiftData, the shape maps 1:1: make `MediaItem`,
// `PlaybackProgress` and the favorite/history records `@Model` types and
// replace the JSON file with a `ModelContext`. The view code only talks
// to this class's published properties and methods, so the swap is local.

@MainActor
final class MediaStore: ObservableObject {
    @Published private(set) var favorites: [MediaItem] = []
    @Published private(set) var history: [MediaItem] = []
    @Published private(set) var progress: [String: PlaybackProgress] = [:]
    /// The user's watchlist ("我的片单"): titles to watch later.
    @Published private(set) var watchlist: [MediaItem] = []
    /// Local 1–5 star ratings, keyed by media id. Only the user's
    /// own ratings — never uploaded anywhere.
    @Published private(set) var ratings: [String: Int] = [:]

    private let storeURL: URL
    private let fileManager = FileManager.default
    private let decoder = JSONDecoder()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    nonisolated static func defaultStoreURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("MediaStore", isDirectory: true)
    }

    init(storeURL: URL = MediaStore.defaultStoreURL()) {
        self.storeURL = storeURL
        try? fileManager.createDirectory(at: storeURL, withIntermediateDirectories: true)
        load()
    }

    // MARK: - Favorites

    func isFavorite(_ item: MediaItem) -> Bool {
        favorites.contains { $0.id == item.id && $0.pluginId == item.pluginId }
    }

    func toggleFavorite(_ item: MediaItem) {
        if isFavorite(item) {
            favorites.removeAll { $0.id == item.id && $0.pluginId == item.pluginId }
        } else {
            favorites.append(item)
        }
        save()
    }

    // MARK: - Watchlist

    func isInWatchlist(_ item: MediaItem) -> Bool {
        watchlist.contains { $0.id == item.id && $0.pluginId == item.pluginId }
    }

    func toggleWatchlist(_ item: MediaItem) {
        if isInWatchlist(item) {
            watchlist.removeAll { $0.id == item.id && $0.pluginId == item.pluginId }
        } else {
            watchlist.append(item)
        }
        save()
    }

    func removeFromWatchlist(_ item: MediaItem) {
        watchlist.removeAll { $0.id == item.id && $0.pluginId == item.pluginId }
        save()
    }

    // MARK: - Local ratings

    func rating(for mediaId: String) -> Int {
        ratings[mediaId] ?? 0
    }

    /// 0 clears the rating; 1...5 sets it.
    func setRating(_ stars: Int, for item: MediaItem) {
        if stars <= 0 {
            ratings.removeValue(forKey: item.id)
        } else {
            ratings[item.id] = min(max(stars, 1), 5)
        }
        save()
    }

    // MARK: - History

    /// Record a view. Most recent first, capped at 100 entries.
    func recordView(_ item: MediaItem) {
        history.removeAll { $0.id == item.id && $0.pluginId == item.pluginId }
        history.insert(item, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        save()
    }

    func clearHistory() {
        history = []
        progress = [:]
        save()
    }

    // MARK: - Playback progress

    func progress(for mediaId: String) -> PlaybackProgress? {
        progress[mediaId]
    }

    func saveProgress(_ value: PlaybackProgress) {
        progress[value.mediaId] = value
        save()
    }

    /// Resume fraction 0...1 for the progress bar, when the total
    /// duration is known. Nil means "unknown duration".
    func progressFraction(for mediaId: String) -> Double? {
        guard let value = progress[mediaId],
              let duration = value.duration, duration > 0 else { return nil }
        return min(max(value.position / duration, 0), 1)
    }

    /// Items with saved progress, most recently updated first — the
    /// "continue watching" rail.
    var continueWatching: [MediaItem] {
        let orderedIds = progress.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.mediaId)
        return orderedIds.compactMap { id in history.first { $0.id == id } }
    }

    // MARK: - Persistence

    private struct Snapshot: Codable {
        var favorites: [MediaItem]
        var history: [MediaItem]
        var progress: [String: PlaybackProgress]
        // Added later: defaulted so old snapshots still decode.
        var watchlist: [MediaItem] = []
        var ratings: [String: Int] = [:]
    }

    private var snapshotURL: URL { storeURL.appendingPathComponent("store.json") }

    private func load() {
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return }
        favorites = snapshot.favorites
        history = snapshot.history
        progress = snapshot.progress
        watchlist = snapshot.watchlist
        ratings = snapshot.ratings
        // The built-in public-domain library was removed on 2026-12-02:
        // drop any saved references to its videos so "继续观看" and
        // favorites never point at titles that no longer exist.
        purgeRemovedBuiltinEntries()
    }

    /// Remove entries whose plugin is the old built-in library
    /// (`builtin.public-domain`). The bookshelf was never stored here,
    /// so nothing about the novels is touched.
    private func purgeRemovedBuiltinEntries() {
        let before = favorites.count + history.count + watchlist.count + progress.count
        favorites.removeAll { $0.pluginId == "builtin.public-domain" }
        history.removeAll { $0.pluginId == "builtin.public-domain" }
        watchlist.removeAll { $0.pluginId == "builtin.public-domain" }
        progress = progress.filter { key, _ in
            // Progress keys are media ids; the builtin videos used
            // their library ids, which no longer resolve anywhere.
            !key.hasPrefix("pd-")
        }
        ratings = ratings.filter { key, _ in !key.hasPrefix("pd-") }
        let after = favorites.count + history.count + watchlist.count + progress.count
        if before != after { save() }
    }

    private func save() {
        let snapshot = Snapshot(
            favorites: favorites,
            history: history,
            progress: progress,
            watchlist: watchlist,
            ratings: ratings
        )
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: snapshotURL, options: [.atomic])
    }
}
