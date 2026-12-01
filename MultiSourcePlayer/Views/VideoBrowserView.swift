// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Video browser (grid + detail)

struct VideoBrowserView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var selected: MediaItem?
    @State private var categories: [SourceCategory] = []
    @State private var selectedCategory = "all"

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ScrollView {
                if !categories.isEmpty {
                    categoryPicker
                }
                if listing.isLoading && listing.items.isEmpty {
                    ProgressView().padding()
                } else if listing.items.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(listing.items) { item in
                            Button { selected = item } label: {
                                VideoCard(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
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

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("还没有视频")
                .font(.headline)
            Text("安装一个提供视频的插件后，这里会出现内容。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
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

// MARK: - Video card + detail

struct VideoCard: View {
    var item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: item.coverURL, width: 170, height: 96)
                .frame(maxWidth: .infinity)
            Text(item.title)
                .font(.subheadline)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let author = item.author {
                Text(author).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct VideoDetailView: View {
    var item: MediaItem

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @State private var episodes: [Episode] = []
    @State private var playing: Episode?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CoverImage(url: item.coverURL, width: 360, height: 200)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.title2).bold()
                    if let author = item.author {
                        Text(author).foregroundStyle(.secondary)
                    }
                    if let description = item.description {
                        Text(description).font(.body)
                    }
                    HStack {
                        Button(mediaStore.isFavorite(item) ? "已收藏" : "收藏") {
                            mediaStore.toggleFavorite(item)
                        }
                        .buttonStyle(.bordered)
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
                        Button {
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
                        .padding(.horizontal)
                    }
                }
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadEpisodes() }
        .sheet(item: $playing) { episode in
            if let url = episode.playURL {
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
                                updatedAt: Date()
                            ))
                        },
                        episodes: episodes,
                        onSelectEpisode: { next in playing = next },
                        switchSourceItem: item,
                        onSwitchSource: { plugin, newEpisode in
                            Task { await switchTo(plugin: plugin, episode: newEpisode) }
                        }
                    )
                }
            }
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
