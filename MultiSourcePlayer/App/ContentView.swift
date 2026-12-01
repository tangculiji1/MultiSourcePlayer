// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

/// Root view: eight tabs.
///
///  - 首页: hero banner, continue watching, featured, genre filter.
///  - 短剧: vertical swipe feed of short dramas.
///  - 视频: browsable video grid with detail + player.
///  - 漫画: manga library grid with reader.
///  - 小说: local TXT/EPUB library + reader (Legado-style rules).
///  - 直播: M3U channels + EPG, reusing the video player.
///  - 搜索: search across all enabled plugins + the built-in library.
///  - 我的: watchlist, downloads, favorites, history, plugins, settings.
///
/// Note: iOS shows at most five tabs in the tab bar and puts the rest
/// under "更多" (More). The order above keeps the home tab first so a
/// fresh install lands on the featured library.
struct ContentView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "house") }

            ShortDramaFeedView()
                .tabItem { Label("短剧", systemImage: "film.stack") }

            VideoBrowserView()
                .tabItem { Label("视频", systemImage: "play.rectangle.on.rectangle") }

            MangaLibraryView()
                .tabItem { Label("漫画", systemImage: "book.pages") }

            NovelLibraryView()
                .tabItem { Label("小说", systemImage: "book") }

            LiveView()
                .tabItem { Label("直播", systemImage: "tv") }

            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }

            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
    }
}

// MARK: - Profile tab ("我的")

/// Watchlist, downloads, favorites, history, plugin management and
/// settings in one place.
struct ProfileView: View {
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var downloadManager: DownloadManager
    @State private var showingPlugins = false
    @State private var showingSettings = false
    @State private var selected: MediaItem?
    @State private var offlinePlaying: DownloadedItem?

    var body: some View {
        NavigationStack {
            List {
                Section("继续观看") {
                    if mediaStore.continueWatching.isEmpty {
                        Text("还没有观看记录")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(mediaStore.continueWatching) { item in
                            profileRow(for: item)
                        }
                    }
                }

                Section("我的片单") {
                    if mediaStore.watchlist.isEmpty {
                        Text("还没有加入片单\n在影片详情页点「加入片单」即可稍后观看。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(mediaStore.watchlist) { item in
                            profileRow(for: item)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                mediaStore.removeFromWatchlist(mediaStore.watchlist[index])
                            }
                        }
                    }
                }

                Section("我的下载") {
                    if downloadManager.downloads.isEmpty {
                        Text("还没有下载\n在影片详情页点下载图标即可离线保存，随时离线播放。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(downloadManager.downloads) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.subheadline)
                                        .lineLimit(2)
                                    Text(formattedSize(item.sizeBytes))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    offlinePlaying = item
                                } label: {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                }
                                .buttonStyle(.plain)
                                Button(role: .destructive) {
                                    downloadManager.delete(item)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section("我的收藏") {
                    if mediaStore.favorites.isEmpty {
                        Text("还没有收藏")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(mediaStore.favorites) { item in
                            profileRow(for: item)
                        }
                    }
                }

                Section("观看历史") {
                    if mediaStore.history.isEmpty {
                        Text("还没有观看历史")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(mediaStore.history.prefix(10))) { item in
                            profileRow(for: item)
                        }
                        if mediaStore.history.count > 1 {
                            Button("清空历史", role: .destructive) {
                                mediaStore.clearHistory()
                            }
                        }
                    }
                }

                Section {
                    Button("插件管理") { showingPlugins = true }
                    Button("设置") { showingSettings = true }
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showingPlugins) { PluginManagerView() }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .navigationDestination(item: $selected) { item in
                VideoDetailView(item: item)
            }
            .sheet(item: $offlinePlaying) { item in
                NavigationStack {
                    VideoPlayerView(url: downloadManager.localURL(for: item), title: item.title)
                }
            }
        }
    }

    /// A row that opens the video detail page for playable video
    /// kinds; manga / novel / live history entries stay plain rows
    /// (their detail pages live in their own tabs).
    @ViewBuilder
    private func profileRow(for item: MediaItem) -> some View {
        switch item.kind {
        case .video, .shortDrama:
            Button { selected = item } label: {
                MediaRow(item: item)
            }
            .buttonStyle(.plain)
        default:
            MediaRow(item: item)
        }
    }

    private func formattedSize(_ bytes: Int64) -> String {
        if bytes >= 1_000_000 {
            return String(format: "%.1f MB · 已下载", Double(bytes) / 1_000_000)
        } else if bytes > 0 {
            return String(format: "%.0f KB · 已下载", Double(bytes) / 1_000)
        }
        return "已下载"
    }
}

// MARK: - Shared rows

/// One media row used by history, favorites, watchlist and search
/// results. Shows the user's star rating and resume progress when set.
struct MediaRow: View {
    var item: MediaItem
    @EnvironmentObject private var mediaStore: MediaStore

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: item.coverURL, width: 56, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                if let author = item.author {
                    Text(author).font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(item.kind.displayName)
                    if let count = item.episodeCount { Text("\(count)集") }
                    if let count = item.chapterCount { Text("\(count)话") }
                    Text(item.pluginId).foregroundStyle(.tertiary)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack(spacing: 2) {
                    let stars = mediaStore.rating(for: item.id)
                    if stars > 0 {
                        ForEach(0..<stars, id: \.self) { _ in
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                        }
                    }
                    if let fraction = mediaStore.progressFraction(for: item.id) {
                        Text("已看 \(Int(fraction * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Cover image with a graceful placeholder while loading or on failure.
struct CoverImage: View {
    var url: URL?
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        placeholder
                    case .empty:
                        ProgressView()
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .cornerRadius(8)
    }

    private var placeholder: some View {
        ZStack {
            Color.gray.opacity(0.25)
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
        }
    }
}
