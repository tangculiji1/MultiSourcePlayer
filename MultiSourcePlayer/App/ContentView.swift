// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

/// Root view: seven tabs.
///
///  - 短剧: vertical swipe feed of short dramas.
///  - 视频: browsable video grid with detail + player.
///  - 漫画: manga library grid with reader.
///  - 小说: local TXT/EPUB library + reader (Legado-style rules).
///  - 直播: M3U channels + EPG, reusing the video player.
///  - 搜索: search across all enabled plugins.
///  - 我的: plugins, favorites, history, settings.
///
/// Note: iOS shows at most five tabs in the tab bar and puts the rest
/// under "更多" (More). The order above keeps the three original tabs
/// first so a fresh install looks the same as before.
struct ContentView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore

    var body: some View {
        TabView {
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

/// Favorites, history, plugin management and settings in one place.
struct ProfileView: View {
    @EnvironmentObject private var mediaStore: MediaStore
    @State private var showingPlugins = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section("继续观看") {
                    if mediaStore.continueWatching.isEmpty {
                        Text("还没有观看记录")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(mediaStore.continueWatching) { item in
                            MediaRow(item: item)
                        }
                    }
                }

                Section("我的收藏") {
                    if mediaStore.favorites.isEmpty {
                        Text("还没有收藏")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(mediaStore.favorites) { item in
                            MediaRow(item: item)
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
        }
    }
}

// MARK: - Shared rows

/// One media row used by history, favorites and search results.
struct MediaRow: View {
    var item: MediaItem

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
