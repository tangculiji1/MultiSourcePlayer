// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Video browser (grid + detail)
//
// Two sources in one view: the built-in public-domain library
// (always available) on top, then videos from installed plugins.
// Genre chips and the sort menu apply to both sections.

struct VideoBrowserView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var selected: MediaItem?
    @State private var categories: [SourceCategory] = []
    @State private var selectedCategory = "all"
    @State private var selectedGenre = "全部"
    @State private var sortOrder: HomeSortOrder = .newest

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    private var filteredLibrary: [MediaItem] {
        sortItems(filterByGenre(PublicDomainLibrary.videos))
    }

    private var filteredPluginItems: [MediaItem] {
        sortItems(filterByGenre(listing.items))
    }

    private func filterByGenre(_ items: [MediaItem]) -> [MediaItem] {
        guard selectedGenre != "全部" else { return items }
        let aliases: [String: [String]] = [
            "动画": ["animation"],
            "科幻": ["sci-fi", "science fiction"],
            "恐怖": ["horror"],
            "喜剧": ["comedy"],
            "经典": ["classic"],
        ]
        return items.filter { item in
            item.tags.contains(selectedGenre)
                || (aliases[selectedGenre] ?? []).contains { alias in
                    item.tags.contains { $0.lowercased().contains(alias) }
                }
        }
    }

    private func sortItems(_ items: [MediaItem]) -> [MediaItem] {
        switch sortOrder {
        case .newest:
            return items.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        case .title:
            return items.sorted { $0.title < $1.title }
        case .longest:
            return items.sorted {
                (PublicDomainLibrary.duration(for: $0.id) ?? 0)
                    > (PublicDomainLibrary.duration(for: $1.id) ?? 0)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    publicDomainSection

                    if !categories.isEmpty {
                        categoryPicker
                    }

                    VStack(spacing: 12) {
                        HStack {
                            SectionHeaderView(title: "插件视频")
                            Spacer()
                            Menu {
                                ForEach(HomeSortOrder.allCases, id: \.self) { order in
                                    Button(order.displayName) { sortOrder = order }
                                }
                            } label: {
                                Label(sortOrder.displayName, systemImage: "arrow.up.arrow.down")
                                    .font(.subheadline)
                            }
                            .padding(.trailing)
                        }
                        GenreChipRowView(genres: PublicDomainLibrary.genres, selected: $selectedGenre)
                        if listing.isLoading && listing.items.isEmpty {
                            SkeletonPosterGridView(count: 4)
                        } else if filteredPluginItems.isEmpty {
                            EmptyStateView(
                                icon: "play.rectangle.on.rectangle",
                                title: "还没有视频",
                                message: "安装一个提供视频的插件后，这里会出现内容。公有领域片库的影片在上方。"
                            )
                        } else {
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(filteredPluginItems) { item in
                                    Button { selected = item } label: {
                                        PosterCardView(
                                            item: item,
                                            width: 170,
                                            height: 230,
                                            progress: mediaStore.progressFraction(for: item.id)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("视频")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task { await load() }
            .navigationDestination(item: $selected) { item in
                VideoDetailView(item: item)
            }
        }
    }

    private var publicDomainSection: some View {
        VStack(spacing: 12) {
            SectionHeaderView(title: "公有领域片库")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(filteredLibrary) { item in
                        Button { selected = item } label: {
                            PosterCardView(
                                item: item,
                                width: 140,
                                height: 200,
                                progress: mediaStore.progressFraction(for: item.id)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            if filteredLibrary.isEmpty {
                Text("这个类型下没有公有领域影片。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(id: "all", name: "全部")
                ForEach(categories) { category in
                    categoryChip(id: category.id, name: category.name)
                }
            }
            .padding(.horizontal)
        }
    }

    private func categoryChip(id: String, name: String) -> some View {
        Button {
            selectedCategory = id
            Task { await listing.load(kind: .video, category: id) }
        } label: {
            Text(name)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selectedCategory == id ? Color.accentColor : Color.gray.opacity(0.2))
                .foregroundStyle(selectedCategory == id ? .white : .primary)
                .clipShape(Capsule())
        }
    }

    private func load() async {
        listing.bind(to: pluginManager)
        await listing.load(kind: .video)
        var all: [SourceCategory] = []
        for plugin in pluginManager.enabledPlugins where plugin.manifest.kinds.contains(.video) {
            all.append(contentsOf: (try? await pluginManager.categories(on: plugin)) ?? [])
        }
        categories = all
    }
}

// MARK: - Video detail

struct VideoDetailView: View {
    var item: MediaItem

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var downloadManager: DownloadManager
    @State private var episodes: [Episode] = []
    @State private var playing: Episode?
    @State private var playingOfflineURL: URL?
    @State private var errorMessage: String?

    private var ratingBinding: Binding<Int> {
        Binding(
            get: { mediaStore.rating(for: item.id) },
            set: { mediaStore.setRating($0, for: item) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CoverImage(url: item.coverURL, width: 360, height: 200)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
                    .padding(.horizontal)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.title2).bold()
                    if let author = item.author {
                        Text(author).foregroundStyle(.secondary)
                    }
                    if let description = item.description {
                        Text(description).font(.body)
                    }
                    HStack(spacing: 6) {
                        ForEach(item.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.15), in: Capsule())
                        }
                    }
                    HStack {
                        StarRatingView(rating: ratingBinding)
                        Text("我的评分")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Button(mediaStore.isFavorite(item) ? "已收藏" : "收藏") {
                            mediaStore.toggleFavorite(item)
                        }
                        .buttonStyle(.bordered)
                        Button(mediaStore.isInWatchlist(item) ? "已在片单" : "加入片单") {
                            mediaStore.toggleWatchlist(item)
                        }
                        .buttonStyle(.bordered)
                        if let firstURL = episodes.first?.playURL {
                            ShareLink(item: firstURL) {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }
                        if let progress = mediaStore.progress(for: item.id),
                           progress.position > 0 {
                            Text("上次看到 \(Int(progress.position)) 秒")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal)

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).padding(.horizontal)
                }

                if !episodes.isEmpty {
                    Text("选集").font(.headline).padding(.horizontal)
                    ForEach(episodes) { episode in
                        HStack {
                            Button {
                                playingOfflineURL = nil
                                playing = episode
                                mediaStore.recordView(item)
                            } label: {
                                HStack {
                                    Text("第 \(episode.index + 1) 集")
                                    Text(episode.title).foregroundStyle(.secondary)
                                    Spacer()
                                    Image(systemName: "play.circle")
                                }
                            }
                            .buttonStyle(.plain)
                            downloadButton(for: episode)
                        }
                        .padding(.horizontal)
                    }
                }
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadEpisodes() }
        .sheet(item: $playing) { episode in
            let url = playingOfflineURL ?? episode.playURL
            if let url {
                NavigationStack {
                    VideoPlayerView(
                        url: url,
                        title: episode.title,
                        startAt: mediaStore.progress(for: item.id)?.episodeId == episode.id
                            ? (mediaStore.progress(for: item.id)?.position ?? 0) : 0,
                        onProgress: { position in
                            mediaStore.saveProgress(PlaybackProgress(
                                mediaId: item.id,
                                episodeId: episode.id,
                                position: position,
                                updatedAt: Date(),
                                duration: episode.duration
                            ))
                        },
                        episodes: episodes,
                        onSelectEpisode: { next in
                            playingOfflineURL = nil
                            playing = next
                        },
                        switchSourceItem: item,
                        onSwitchSource: { plugin, newEpisode in
                            Task { await switchTo(plugin: plugin, episode: newEpisode) }
                        }
                    )
                }
                .onDisappear { playingOfflineURL = nil }
            }
        }
    }

    /// Download / offline-play button for one episode.
    @ViewBuilder
    private func downloadButton(for episode: Episode) -> some View {
        if downloadManager.isDownloaded(episodeId: episode.id) {
            Button {
                playingOfflineURL = downloadManager.localURL(forEpisodeId: episode.id)
                playing = episode
                mediaStore.recordView(item)
            } label: {
                Label("离线", systemImage: "arrow.down.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            }
            .buttonStyle(.plain)
        } else if downloadManager.activeDownloads.contains(episode.id) {
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.small)
                if let fraction = downloadManager.progress[episode.id] {
                    Text("\(Int(fraction * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } else {
            Button {
                downloadManager.download(episode: episode, title: "\(item.title) · \(episode.title)")
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .disabled(episode.playURL == nil)
        }
    }

    /// Switch playback to another source's episode for the same title,
    /// resolving its play URL first when the episode carries none.
    private func switchTo(plugin: InstalledPlugin, episode: Episode) async {
        if episode.playURL != nil {
            await MainActor.run { playing = episode }
            return
        }
        guard let url = try? await pluginManager.playURL(episodeId: episode.id, on: plugin) else { return }
        var resolved = episode
        resolved.playURL = url
        await MainActor.run { playing = resolved }
    }

    private func loadEpisodes() async {
        // Built-in public-domain items have no plugin: episodes come
        // straight from the library.
        if item.pluginId == PublicDomainLibrary.pluginId {
            episodes = PublicDomainLibrary.episodes(for: item.id)
            return
        }
        guard let plugin = pluginManager.enabledPlugins.first(where: { $0.id == item.pluginId }) else {
            errorMessage = "提供该内容的插件未启用。"
            return
        }
        do {
            episodes = try await pluginManager.episodes(id: item.id, on: plugin)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
