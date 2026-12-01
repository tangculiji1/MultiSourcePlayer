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
