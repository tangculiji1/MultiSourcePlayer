// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

/// Root view: five tabs, the way 映匣's phone bar reads.
///
///  - 首页: editorial hero, continue watching, rails and the poster wall.
///  - 短剧: vertical swipe feed of short dramas.
///  - 视频: browsable video wall with detail + player.
///  - 漫画: manga library grid with reader.
///  - 我的: library, downloads, plugins, sources and settings.
///
/// 小说、直播、搜索 live inside 我的 (or behind the home search button)
/// so the bar stays at five slots, which is what iOS shows without
/// collapsing the rest into "更多".
struct ContentView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("首页", systemImage: "play.rectangle.fill") }

            ShortDramaBrowserView()
                .tabItem { Label("短剧", systemImage: "film.stack.fill") }

            VideoBrowserView()
                .tabItem { Label("视频", systemImage: "square.grid.2x2.fill") }

            MangaLibraryView()
                .tabItem { Label("漫画", systemImage: "book.fill") }

            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
        }
        .tint(Palette.accent)
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}

// MARK: - Profile tab ("我的")

private enum ProfileRoute: Hashable {
    case favorites
    case history
    case watchlist
    case downloads
}

/// The library hub: a header, continue watching, a grid of glass tiles,
/// and the app's credit line — 映匣's Settings-first "my" page.
struct ProfileView: View {
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var downloadManager: DownloadManager
    @EnvironmentObject private var pluginManager: PluginManager

    @State private var showingPlugins = false
    @State private var showingSettings = false
    @State private var showingSources = false
    @State private var showingNovels = false
    @State private var showingLive = false
    @State private var showingSearch = false
    @State private var selected: MediaItem?

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) · \(build)"
    }

    private var tiles: [ProfileTile] {
        [
            ProfileTile(icon: "heart.fill", title: "我的收藏", detail: "\(mediaStore.favorites.count) 部", tint: Palette.rose, route: .favorites),
            ProfileTile(icon: "clock.arrow.circlepath", title: "观看历史", detail: "\(mediaStore.history.count) 条", tint: Palette.cyan, route: .history),
            ProfileTile(icon: "bookmark.fill", title: "我的片单", detail: "\(mediaStore.watchlist.count) 部", tint: Palette.indigo, route: .watchlist),
            ProfileTile(icon: "arrow.down.circle.fill", title: "我的下载", detail: "\(downloadManager.downloads.count) 个", tint: Palette.teal, route: .downloads),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    if !mediaStore.continueWatching.isEmpty {
                        continueSection
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(tiles) { tile in
                            NavigationLink(value: tile.route) {
                                IconTileView(icon: tile.icon, title: tile.title, detail: tile.detail, tint: tile.tint)
                            }
                            .buttonStyle(LiftButtonStyle())
                        }
                    }
                    .padding(.horizontal, DSLayout.gutter)

                    moreSection

                    credit
                }
                .padding(.vertical, 18)
            }
            .background { ScreenBackdrop() }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ProfileRoute.self) { route in
                destination(for: route)
            }
            .navigationDestination(item: $selected) { item in
                VideoDetailView(item: item)
            }
            .sheet(isPresented: $showingPlugins) { PluginManagerView() }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: $showingSources) { SourcesView() }
            .sheet(isPresented: $showingNovels) { NovelLibraryView() }
            .sheet(isPresented: $showingLive) { LiveView() }
            .sheet(isPresented: $showingSearch) { SearchView() }
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.indigo, Palette.cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 60, height: 60)

            VStack(alignment: .leading, spacing: 3) {
                Text("MultiSourcePlayer")
                    .font(.system(size: 19, weight: .semibold))
                Text("版本 \(version) · 插件引擎 \(pluginManager.engineName)")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassPanel()
        .padding(.horizontal, DSLayout.gutter)
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            SectionHeaderView(title: "继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSLayout.cardSpacing) {
                    ForEach(mediaStore.continueWatching) { item in
                        Button { selected = item } label: {
                            ContinueWatchingCardView(item: item, progress: mediaStore.progress(for: item.id))
                        }
                        .buttonStyle(LiftButtonStyle())
                    }
                }
                .padding(.horizontal, DSLayout.gutter)
            }
        }
    }

    private var moreSection: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            Text("更多")
                .font(.system(size: 21, weight: .semibold))
                .padding(.horizontal, DSLayout.gutter)

            VStack(spacing: 0) {
                entryRow(icon: "book.fill", tint: Palette.amber, title: "小说库", detail: "公有领域书库与本地导入") { showingNovels = true }
                divider
                entryRow(icon: "dot.radiowaves.left.and.right", tint: Palette.teal, title: "直播", detail: "导入 M3U 频道与 EPG") { showingLive = true }
                divider
                entryRow(icon: "magnifyingglass", tint: Palette.cyan, title: "搜索", detail: "跨所有已启用源聚合搜索") { showingSearch = true }
                divider
                entryRow(icon: "puzzlepiece.extension.fill", tint: Palette.indigo, title: "插件管理", detail: "安装、启用与订阅导入") { showingPlugins = true }
                divider
                entryRow(icon: "square.grid.2x2", tint: Palette.rose, title: "源管理", detail: "插件源与 TVBox 配置") { showingSources = true }
                divider
                entryRow(icon: "slider.horizontal.3", tint: Palette.cyan, title: "设置", detail: "播放、弹幕、画质与存储") { showingSettings = true }
            }
            .glassPanel()
            .padding(.horizontal, DSLayout.gutter)
        }
    }

    private var credit: some View {
        VStack(spacing: 4) {
            Text("MultiSourcePlayer · GPL-3.0")
                .font(.system(size: 11, weight: .medium))
            Text("本应用不自带任何真实内容源，内置内容均为公有领域。")
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private var divider: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 0.6)
            .padding(.leading, 54)
    }

    private func entryRow(icon: String, tint: Color, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.56))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func destination(for route: ProfileRoute) -> some View {
        switch route {
        case .favorites:
            SavedListPage(title: "我的收藏", items: mediaStore.favorites, emptyMessage: "还没有收藏。详情页点心形即可收藏。")
        case .history:
            SavedListPage(title: "观看历史", items: mediaStore.history, emptyMessage: "还没有观看记录。")
        case .watchlist:
            SavedListPage(title: "我的片单", items: mediaStore.watchlist, emptyMessage: "片单是空的。详情页点「加入片单」即可。")
        case .downloads:
            DownloadsPage()
        }
    }
}

/// One tile in the profile grid.
private struct ProfileTile: Identifiable {
    var id: String { title }
    let icon: String
    let title: String
    let detail: String
    let tint: Color
    let route: ProfileRoute
}

// MARK: - Saved lists

/// A poster wall of saved items (favorites, history, watchlist).
struct SavedListPage: View {
    var title: String
    var items: [MediaItem]
    var emptyMessage: String

    @State private var selected: MediaItem?

    var body: some View {
        ScrollView(showsIndicators: false) {
            if items.isEmpty {
                EmptyStateView(icon: "tray", title: "这里是空的", message: emptyMessage)
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: DSLayout.posterColumns, spacing: DSLayout.gridRowSpacing) {
                    ForEach(items) { item in
                        Button { selected = item } label: {
                            PosterCardView(item: item, width: 110, height: 156)
                        }
                        .buttonStyle(LiftButtonStyle())
                    }
                }
                .padding(DSLayout.gutter)
            }
        }
        .background { ScreenBackdrop() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selected) { item in
            VideoDetailView(item: item)
        }
    }
}

/// My downloads: offline playback and deletion.
struct DownloadsPage: View {
    @EnvironmentObject private var downloadManager: DownloadManager
    @State private var offlinePlaying: DownloadedItem?

    var body: some View {
        ScrollView(showsIndicators: false) {
            if downloadManager.downloads.isEmpty {
                EmptyStateView(
                    icon: "arrow.down.circle",
                    title: "还没有下载",
                    message: "在影片详情页点下载图标即可离线保存，随时离线播放。"
                )
                .padding(.top, 40)
            } else {
                VStack(spacing: 0) {
                    ForEach(downloadManager.downloads) { item in
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Palette.teal)
                                .frame(width: 32, height: 32)
                                .background(Palette.teal.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .lineLimit(2)
                                Text(formattedSize(item.sizeBytes))
                                    .font(.system(size: 12, design: .rounded))
                                    .foregroundStyle(.primary.opacity(0.56))
                            }
                            Spacer(minLength: 8)
                            Button { offlinePlaying = item } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(Palette.accent)
                            }
                            .buttonStyle(.plain)
                            Button(role: .destructive) {
                                downloadManager.delete(item)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        if item.id != downloadManager.downloads.last?.id {
                            Rectangle().fill(Palette.hairline).frame(height: 0.6).padding(.leading, 58)
                        }
                    }
                }
                .glassPanel()
                .padding(DSLayout.gutter)
            }
        }
        .background { ScreenBackdrop() }
        .navigationTitle("我的下载")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $offlinePlaying) { item in
            NavigationStack {
                VideoPlayerView(url: downloadManager.localURL(for: item), title: item.title)
            }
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
            CoverImage(url: item.coverURL, width: 52, height: 70)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(2)
                if let author = item.author {
                    Text(author)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(item.kind.displayName)
                    if let count = item.episodeCount { Text("\(count)集") }
                    if let count = item.chapterCount { Text("\(count)话") }
                }
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.primary.opacity(0.56))
                HStack(spacing: 2) {
                    let stars = mediaStore.rating(for: item.id)
                    if stars > 0 {
                        ForEach(0..<stars, id: \.self) { _ in
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Palette.amber)
                        }
                    }
                    if let fraction = mediaStore.progressFraction(for: item.id) {
                        Text("已看 \(Int(fraction * 100))%")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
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
                        ZStack {
                            Palette.raised
                            ProgressView().controlSize(.small)
                        }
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
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            Palette.raised
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
        }
    }
}
