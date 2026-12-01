// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVKit
import SwiftUI

// MARK: - Short drama feed (vertical swipe)

/// Full-screen vertical feed: one episode per page, swipe up/down to
/// move. Only the visible page plays; the neighbours are preloaded by
/// AVPlayer's own buffering. Double-tap to like, tap the title for the
/// episode list.
struct ShortDramaFeedView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var episodes: [Episode] = []
    @State private var currentIndex = 0
    @State private var liked: Set<String> = []
    @State private var followed: Set<String> = []
    @State private var showingEpisodes = false
    @State private var selectedMedia: MediaItem?
    @State private var isLoading = false

    /// Only the current page plus a small window is materialised. A long
    /// drama can carry 100+ episodes and a `TabView` that holds every
    /// page at once is both slow and crash-prone.
    private var windowRange: [Int] {
        guard !episodes.isEmpty else { return [] }
        let lower = max(0, currentIndex - 1)
        let upper = min(episodes.count - 1, currentIndex + 3)
        guard lower <= upper else { return [min(currentIndex, episodes.count - 1)] }
        return Array(lower...upper)
    }

    /// How many episodes we pull from a source; the sheet can still page
    /// through all of them later.
    private let feedEpisodeLimit = 80

    var body: some View {
        NavigationStack {
            ZStack {
                if episodes.isEmpty {
                    emptyState
                } else {
                    TabView(selection: $currentIndex) {
                        ForEach(windowRange, id: \.self) { index in
                            ShortDramaPage(
                                episode: episodes[index],
                                isActive: index == currentIndex,
                                isLiked: liked.contains(episodes[index].id),
                                isFollowed: followed.contains(episodes[index].mediaId),
                                onLike: { liked.toggle(episodes[index].id) },
                                onFollow: { followed.toggle(episodes[index].mediaId) },
                                onShowEpisodes: { showingEpisodes = true },
                                onAdvance: {
                                    if currentIndex + 1 < episodes.count {
                                        currentIndex += 1
                                    }
                                }
                            )
                            .id(episodes[index].id)
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .ignoresSafeArea()
                }
            }
            .navigationTitle("短剧")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: currentIndex) { _, newValue in
                resolveStreams(around: newValue)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .sheet(isPresented: $showingEpisodes) {
                EpisodeListSheet(episodes: episodes, currentIndex: $currentIndex)
            }
            .task { await load() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if isLoading {
                ProgressView()
                Text("正在加载短剧…").foregroundStyle(.secondary)
            } else {
                Image(systemName: "film.stack")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(listing.lastError ?? "还没有短剧")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("安装一个提供短剧的插件后，这里会出现内容。\n自带的示例插件只包含公有领域演示视频。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
    }

    /// Load short dramas from every enabled plugin, then take the first
    /// title's episodes as the feed. (A production feed would interleave
    /// titles; the episode-list sheet lets the user switch titles.)
    @MainActor
    private func load() async {
        listing.bind(to: pluginManager)
        isLoading = true
        defer { isLoading = false }
        await listing.load(kind: .shortDrama)
        guard let first = listing.items.first,
              let plugin = pluginManager.enabledPlugins.first(where: { $0.id == first.pluginId }) else {
            episodes = []
            return
        }
        selectedMedia = first
        mediaStore.recordView(first)
        var loaded = (try? await pluginManager.episodes(id: first.id, on: plugin)) ?? []
        guard !loaded.isEmpty else {
            episodes = []
            return
        }
        if loaded.count > feedEpisodeLimit {
            loaded = Array(loaded.prefix(feedEpisodeLimit))
        }
        // Plugins that only resolve a stream on `play` (i短剧 does) need
        // the first pages prefetched, or the feed would open on black.
        for index in loaded.indices.prefix(3) where loaded[index].playURL == nil {
            if let url = try? await pluginManager.playURL(episodeId: loaded[index].id, on: plugin) {
                loaded[index].playURL = url
            }
        }
        episodes = loaded
        currentIndex = 0
        resolveStreams(around: 0)
    }

    /// Resolve streams for the visible page and the next few, so swiping
    /// up never lands on a page that is still without a URL.
    @MainActor
    private func resolveStreams(around index: Int) {
        guard let media = selectedMedia,
              !episodes.isEmpty,
              episodes.indices.contains(index),
              let plugin = pluginManager.enabledPlugins.first(where: { $0.id == media.pluginId }) else { return }
        let upper = min(index + 3, episodes.count - 1)
        guard index <= upper else { return }
        for position in index...upper where episodes[position].playURL == nil {
            let episodeId = episodes[position].id
            Task { @MainActor in
                guard !episodes.contains(where: { $0.id == episodeId && $0.playURL != nil }) else { return }
                guard let url = try? await pluginManager.playURL(episodeId: episodeId, on: plugin) else { return }
                if let slot = episodes.firstIndex(where: { $0.id == episodeId }) {
                    episodes[slot].playURL = url
                }
            }
        }
    }
}

// MARK: - One page of the feed

struct ShortDramaPage: View {
    var episode: Episode
    var isActive: Bool
    var isLiked: Bool
    var isFollowed: Bool
    var onLike: () -> Void
    var onFollow: () -> Void
    var onShowEpisodes: () -> Void
    var onAdvance: (() -> Void)? = nil

    @State private var player: AVPlayer?
    @State private var showUI = true
    @State private var isLongPressing = false
    @StateObject private var gestureState = PlayerGestureState()
    @ObservedObject private var settings = PlaybackSettingsStore.shared

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let player {
                // Same self-drawn surface as the full player: no AVKit chrome,
                // fill/fit under our control.
                PlayerSurface(player: player, fills: false)
                    .ignoresSafeArea()
                    .onChange(of: isActive) { _, active in
                        if active { player.play() } else { player.pause() }
                    }
                    .onAppear { if isActive { player.play() } }
                    .onDisappear { player.pause() }
            } else {
                Color.black
            }

            // Right-hand action rail.
            if showUI {
                VStack(spacing: 20) {
                    Button(action: onLike) {
                        actionIcon(systemName: isLiked ? "heart.fill" : "heart",
                                   tint: isLiked ? .red : .white)
                    }
                    Button(action: onFollow) {
                        actionIcon(systemName: isFollowed ? "person.fill.checkmark" : "plus.circle",
                                   tint: .white)
                    }
                    Button(action: onShowEpisodes) {
                        actionIcon(systemName: "list.bullet", tint: .white)
                    }
                }
                .padding(.trailing, 12)
                .padding(.bottom, 96)
            }

            // Bottom caption.
            if showUI {
                VStack(alignment: .leading, spacing: 6) {
                    Text(episode.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    if let duration = episode.duration {
                        Text("第 \(episode.index + 1) 集 · \(Int(duration)) 秒")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .padding(.bottom, 48)
            }
        }
        .playerGestures(
            state: gestureState,
            onSeekLeft: { skip(by: -10) },
            onSeekRight: { skip(by: 10) },
            onLongPressChanged: { pressing in
                isLongPressing = pressing
                gestureState.isLongPressing = pressing
                player?.rate = pressing ? 2.0 : 1.0
            },
            onBrightnessChanged: { _ in },
            onVolumeChanged: { _ in },
            onPinchToggle: { }
        )
        .onTapGesture { showUI.toggle() }
        .onAppear {
            guard player == nil, let url = episode.playURL else { return }
            attachPlayer(url)
        }
        // End of an episode: advance when auto-play-next is on, otherwise
        // loop while the page is visible. This used to be an
        // `addObserver` whose token was never kept nor removed, so every
        // page left a dangling closure retaing a dead AVPlayer — a
        // reliable way to crash once a short episode ended.
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
            if settings.preferences.autoPlayNext, let onAdvance {
                onAdvance()
            } else {
                player?.seek(to: .zero)
                if isActive { player?.play() }
            }
        }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
        // Plugins that resolve streams on `play` (i短剧) fill the URL
        // in after the page is on screen; attach the player then.
        .onChange(of: episode.playURL) { _, newValue in
            guard let url = newValue, player == nil else { return }
            attachPlayer(url)
        }
        .onChange(of: isActive) { _, active in
            if active { player?.play() } else { player?.pause() }
        }
    }

    private func attachPlayer(_ url: URL) {
        let newPlayer = AVPlayer(url: url)
        newPlayer.actionAtItemEnd = .none
        player = newPlayer
        if isActive { newPlayer.play() }
    }

    private func skip(by seconds: Double) {
        guard let player else { return }
        let current = player.currentTime().seconds
        guard current.isFinite else { return }
        let target = max(0, current + seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    private func actionIcon(systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.title2)
            .foregroundStyle(tint)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.35))
            .clipShape(Circle())
    }
}

// MARK: - Episode list sheet

struct EpisodeListSheet: View {
    var episodes: [Episode]
    @Binding var currentIndex: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Array(episodes.enumerated()), id: \.offset) { index, episode in
                Button {
                    currentIndex = index
                    dismiss()
                } label: {
                    HStack {
                        Text("第 \(episode.index + 1) 集")
                        Text(episode.title).foregroundStyle(.secondary)
                        Spacer()
                        if index == currentIndex {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            .navigationTitle("选集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Small set helpers

private extension Set where Element == String {
    mutating func toggle(_ element: String) {
        if contains(element) { remove(element) } else { insert(element) }
    }
}
