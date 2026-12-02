// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation
import UIKit

// MARK: - Cache manager

/// Two caches, both bounded so the app never grows without limit:
///
///  1. `URLCache` (in-memory + on-disk) for HTTP responses — video
///     thumbnails, covers, and small metadata payloads.
///  2. A file cache under `Caches/MangaPages` for manga page images.
///     Pages are keyed by the SHA-256 of their URL, evicted oldest-first
///     when the total exceeds `maxDiskBytes`.
///
/// Nothing here downloads video for offline playback: video is streamed
/// through KSPlayer. Manga pages are the only media cached to disk, and
/// only while the user is reading them.
final class CacheManager: ObservableObject {
    static let shared = CacheManager()

    /// Maximum disk use for cached manga pages (256 MiB).
    static let maxDiskBytes: Int64 = 256 * 1024 * 1024

    @Published private(set) var diskUsageBytes: Int64 = 0

    private let fileManager = FileManager.default
    private let urlCache: URLCache

    init() {
        urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,   // 32 MiB in memory
            diskCapacity: 128 * 1024 * 1024,    // 128 MiB on disk
            diskPath: "URLCache"
        )
        URLCache.shared = urlCache
        refreshDiskUsage()
    }

    // MARK: - Manga page file cache

    var pagesDirectory: URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("MangaPages", isDirectory: true)
    }

    /// Local file URL for a page image, if already cached.
    func cachedFileURL(for imageURL: URL) -> URL? {
        let file = pagesDirectory.appendingPathComponent(fileName(for: imageURL))
        return fileManager.fileExists(atPath: file.path) ? file : nil
    }

    /// Download a page image (through the shared URLSession, so the
    /// URLCache applies) and store a copy in the page cache.
    /// Returns the local file URL.
    func cachedPage(imageURL: URL) async throws -> URL {
        if let existing = cachedFileURL(for: imageURL) { return existing }
        let (data, _) = try await URLSession.shared.data(from: imageURL)
        try fileManager.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
        let file = pagesDirectory.appendingPathComponent(fileName(for: imageURL))
        try data.write(to: file, options: [.atomic])
        enforceSizeLimit()
        refreshDiskUsage()
        return file
    }

    /// Prefetch the next few pages while the reader is on `index`, so
    /// scrolling feels instant. Failures are ignored — a missing page is
    /// simply fetched when it is displayed.
    func prefetch(pages: [MangaPage], from index: Int, count: Int = 3) {
        let upcoming = pages.dropFirst(index + 1).prefix(count)
        for page in upcoming {
            Task { _ = try? await self.cachedPage(imageURL: page.imageURL) }
        }
    }

    // MARK: - Maintenance

    func clearAll() {
        urlCache.removeAllCachedResponses()
        try? fileManager.removeItem(at: pagesDirectory)
        refreshDiskUsage()
    }

    func refreshDiskUsage() {
        diskUsageBytes = directorySize(pagesDirectory)
    }

    private func fileName(for url: URL) -> String {
        // SHA-256 of the URL, hex-encoded, plus the original extension.
        let digest = SHA256.hex(of: url.absoluteString)
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        return "\(digest).\(ext)"
    }

    private func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// Evict oldest files until the cache fits under the limit.
    private func enforceSizeLimit() {
        var files: [(url: URL, date: Date, size: Int64)] = []
        guard let enumerator = fileManager.enumerator(
            at: pagesDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            files.append((file, values?.contentModificationDate ?? .distantPast,
                          Int64(values?.fileSize ?? 0)))
        }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.date < $1.date }) where total > Self.maxDiskBytes {
            try? fileManager.removeItem(at: file.url)
            total -= file.size
        }
    }
}

// MARK: - Decoded poster image cache
//
// AsyncImage re-decodes its image every time a cell scrolls back on
// screen, which makes poster grids stutter. This cache keeps the
// decoded UIImage (bounded to 480 px on its longest side) in memory
// so a scrolled-back cell draws instantly. A UIImage is retained as
// an optional so a cached "no image here" (invalid data, 404) is not
// re-fetched each time the row reappears either.
enum PosterImageCache {
    private static let cache = NSCache<NSURL, CachedPosterImage>()

    static func image(for url: URL) -> CachedPosterImage? {
        cache.object(forKey: url as NSURL)
    }

    static func store(_ image: CachedPosterImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

/// One cached poster image: the decoded image, or nil when the URL
/// was fetched and produced nothing usable.
final class CachedPosterImage: NSObject {
    let image: UIImage?
    init(_ image: UIImage?) { self.image = image }
}

/// Downloader used by `CachedPosterImageView` in DesignSystem.swift:
/// returns the cached image when present, otherwise fetches the bytes
/// (URLCache-backed), decodes them off the main thread at a bounded
/// size, stores the result and hands it back.
@MainActor
enum PosterImageLoader {
    static func image(for url: URL) async -> UIImage? {
        if let cached = PosterImageCache.image(for: url) {
            return cached.image
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            PosterImageCache.store(CachedPosterImage(nil), for: url)
            return nil
        }
        let decoded = await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data) else { return nil as UIImage? }
            // Decode at a bounded size (2x the largest poster we draw)
            // so a 4K source image never sits in memory at full size.
            let maxSide: CGFloat = 480
            let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
            guard scale < 1 else { return image }
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            UIGraphicsBeginImageContextWithOptions(size, false, 0)
            defer { UIGraphicsEndImageContext() }
            image.draw(in: CGRect(origin: .zero, size: size))
            return UIGraphicsGetImageFromCurrentImageContext() ?? image
        }.value
        PosterImageCache.store(CachedPosterImage(decoded), for: url)
        return decoded
    }
}

// MARK: - SHA-256 (CryptoKit-free, so the file compiles on its own)

enum SHA256 {
    /// Hex-encoded SHA-256. Implemented with CommonCrypto via a tiny
    /// `CryptoKit` import when available; falls back to a stable
    /// non-cryptographic hash only for cache file naming (never for
    /// security). Cache keys only need to be stable and collision-free
    /// in practice, not cryptographically strong.
    static func hex(of string: String) -> String {
        #if canImport(CryptoKit)
        return CryptoKitSHA256.hex(of: string)
        #else
        return FNV1a.hex(of: string)
        #endif
    }
}

#if canImport(CryptoKit)
import CryptoKit

enum CryptoKitSHA256 {
    static func hex(of string: String) -> String {
        let digest = CryptoKit.SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
#endif

/// FNV-1a 64-bit, hex-encoded. Cache-key fallback only.
enum FNV1a {
    static func hex(of string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }
}
