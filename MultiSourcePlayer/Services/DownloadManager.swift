// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation

// MARK: - Offline downloads
//
// Downloads a playable episode to Application Support/Downloads and
// plays it back from the local file, so downloaded films work with no
// network. Only URLs the user explicitly asked to download are
// fetched; the built-in public-domain library is the main source, but
// any episode with a play URL can be downloaded. Metadata is a small
// JSON index next to the files; deleting an entry removes its file.
//
// Concurrency: all state lives on the main actor. The URLSession
// delegate is stateless — the episode id travels in the task's
// `taskDescription`, and the delegate hops back to the main actor
// for every callback.

struct DownloadedItem: Codable, Hashable, Identifiable {
    /// Episode id — unique per downloadable episode.
    var id: String
    var mediaId: String
    var title: String
    var fileName: String
    var remoteURL: URL
    var sizeBytes: Int64
    var downloadedAt: Date
}

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    @Published private(set) var downloads: [DownloadedItem] = []
    /// episodeId -> 0...1 while a download is running.
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var activeDownloads: Set<String> = []

    private struct PendingDownload {
        var mediaId: String
        var title: String
        var fileName: String
        var remoteURL: URL
    }
    private var pending: [String: PendingDownload] = [:]

    private lazy var session: URLSession = {
        URLSession(configuration: .default, delegate: DownloadSessionDelegate(manager: self), delegateQueue: nil)
    }()

    private let fileManager = FileManager.default
    private let decoder = JSONDecoder()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    override init() {
        super.init()
        try? fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        loadIndex()
        // Drop index entries whose file is gone (e.g. user cleared storage).
        let missing = downloads.filter { !fileManager.fileExists(atPath: localURL(for: $0).path) }
        if !missing.isEmpty {
            downloads.removeAll { item in missing.contains { $0.id == item.id } }
            saveIndex()
        }
    }

    // MARK: - Directories

    nonisolated static func defaultDownloadsDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Downloads", isDirectory: true)
    }

    private var downloadsDirectory: URL { Self.defaultDownloadsDirectory() }
    private var indexURL: URL { downloadsDirectory.appendingPathComponent("downloads.json") }

    func localURL(for item: DownloadedItem) -> URL {
        downloadsDirectory.appendingPathComponent(item.fileName)
    }

    func downloadedItem(forEpisodeId episodeId: String) -> DownloadedItem? {
        downloads.first { $0.id == episodeId }
    }

    func isDownloaded(episodeId: String) -> Bool {
        downloadedItem(forEpisodeId: episodeId) != nil
    }

    func localURL(forEpisodeId episodeId: String) -> URL? {
        guard let item = downloadedItem(forEpisodeId: episodeId) else { return nil }
        return localURL(for: item)
    }

    // MARK: - Download

    /// Start (or restart) a download. Safe to call twice: an active
    /// download is left alone, a finished one is not re-downloaded.
    func download(episode: Episode, title: String) {
        guard let remoteURL = episode.playURL else { return }
        guard !isDownloaded(episodeId: episode.id),
              !activeDownloads.contains(episode.id) else { return }
        activeDownloads.insert(episode.id)
        progress[episode.id] = 0
        let ext = sanitizedExtension(from: remoteURL)
        let fileName = sanitizedFileName(episode.id) + "." + ext
        pending[episode.id] = PendingDownload(
            mediaId: episode.mediaId,
            title: title,
            fileName: fileName,
            remoteURL: remoteURL
        )
        let task = session.downloadTask(with: remoteURL)
        task.taskDescription = episode.id
        task.resume()
    }

    func delete(_ item: DownloadedItem) {
        try? fileManager.removeItem(at: localURL(for: item))
        downloads.removeAll { $0.id == item.id }
        saveIndex()
    }

    func delete(episodeId: String) {
        guard let item = downloadedItem(forEpisodeId: episodeId) else { return }
        delete(item)
    }

    // MARK: - Delegate callbacks (called on the main actor)

    fileprivate func updateProgress(episodeId: String, fraction: Double) {
        progress[episodeId] = fraction
    }

    fileprivate func finishDownload(episodeId: String, tempLocation: URL) {
        defer {
            activeDownloads.remove(episodeId)
            progress.removeValue(forKey: episodeId)
            pending.removeValue(forKey: episodeId)
        }
        guard let info = pending[episodeId] else { return }
        let destination = downloadsDirectory.appendingPathComponent(info.fileName)
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: tempLocation, to: destination)
            let size = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
            downloads.removeAll { $0.id == episodeId }
            downloads.insert(DownloadedItem(
                id: episodeId,
                mediaId: info.mediaId,
                title: info.title,
                fileName: info.fileName,
                remoteURL: info.remoteURL,
                sizeBytes: size,
                downloadedAt: Date()
            ), at: 0)
            saveIndex()
        } catch {
            // Move failed: the temp file is discarded by the system.
            return
        }
    }

    fileprivate func failDownload(episodeId: String) {
        activeDownloads.remove(episodeId)
        progress.removeValue(forKey: episodeId)
        pending.removeValue(forKey: episodeId)
    }

    // MARK: - Persistence

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? decoder.decode([DownloadedItem].self, from: data) else {
            downloads = []
            return
        }
        downloads = saved
    }

    private func saveIndex() {
        guard let data = try? encoder.encode(downloads) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }

    // MARK: - File names

    private func sanitizedExtension(from url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v"].contains(ext) ? ext : "mp4"
    }

    private func sanitizedFileName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let name = String(cleaned).prefix(64)
        return name.isEmpty ? UUID().uuidString : String(name)
    }
}

// MARK: - URLSession delegate (stateless, runs off the main actor)

/// Carries no state: the episode id comes from the task's
/// `taskDescription`, and every callback hops to the main actor.
private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate {
    private weak var manager: DownloadManager?

    init(manager: DownloadManager) {
        self.manager = manager
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0,
              let episodeId = downloadTask.taskDescription else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        // The task is main-actor-isolated, so capturing the manager is
        // fine even though DownloadManager is not Sendable.
        Task { @MainActor [weak manager] in
            manager?.updateProgress(episodeId: episodeId, fraction: fraction)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let episodeId = downloadTask.taskDescription else { return }
        Task { @MainActor [weak manager] in
            manager?.finishDownload(episodeId: episodeId, tempLocation: location)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil,
              let episodeId = task.taskDescription else { return }
        Task { @MainActor [weak manager] in
            manager?.failDownload(episodeId: episodeId)
        }
    }
}
