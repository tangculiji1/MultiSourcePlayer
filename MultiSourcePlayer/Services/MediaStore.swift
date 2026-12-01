// SPDX-License-Identifier: GPL-3.0-only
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
    }

    private var snapshotURL: URL { storeURL.appendingPathComponent("store.json") }

    private func load() {
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return }
        favorites = snapshot.favorites
        history = snapshot.history
        progress = snapshot.progress
    }

    private func save() {
        let snapshot = Snapshot(favorites: favorites, history: history, progress: progress)
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: snapshotURL, options: [.atomic])
    }
}
