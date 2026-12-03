// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVKit
import SwiftUI

// MARK: - Short drama browser (tab root)

/// The short-drama tab's front page: a browsable grid of every drama
/// from the installed short-drama plugins, with a plugin filter row
/// on top. Tapping a drama opens the vertical feed for that title.
///
/// The tab used to open straight into a feed for the first title it
/// could find — no list, no plugin picker, and every failure along
/// the way (listing, detail, play-URL resolution) was swallowed, so
/// the tab showed a spinner or a black page with no way to pick
/// anything else.
struct ShortDramaBrowserView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var selectedPluginId: String?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var selectedMedia: MediaItem?
    @State private var selectedPlugin: InstalledPlugin?
    @State private var showingPlugins = false

    private var shortDramaPlugins: [InstalledPlugin] {
        pluginManager.enabledPlugins.filter { $0.manifest.kinds.contains(.shortDrama) }
    }

    private var visibleItems: [MediaItem] {
        guard let selectedPluginId else { return listing.items }
        return listing.items.filter { $0.pluginId == selectedPluginId }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DSLayout.sectionSpacing) {
                    if !shortDramaPlugins.isEmpty {
                        pluginPicker
                    }

                    if isLoading && listing.items.isEmpty {
                        SkeletonPosterGridView(count: 6)
                    } else if let loadError {
                        EmptyStateView(
                            icon: "exclamationmark.triangle",
                            title: "加载失败",
                            message: loadError,
                            actionTitle: "重试"
                        ) { Task { await load() } }
                    } else if visibleItems.isEmpty {
                        EmptyStateView(
                            icon: "film.stack",
                            title: shortDramaPlugins.isEmpty ? "还没有短剧" : "这个源没有内容",
                            message: shortDramaPlugins.isEmpty
                                ? "安装一个提供短剧的插件后，这里会出现内容。本应用不带任何演示视频。"
                                : "已装的插件没有返回剧目，可能是插件需要登录或暂时不可用。",
                            actionTitle: shortDramaPlugins.isEmpty ? "添加插件" : nil
                        ) { showingPlugins = true }
                    } else {
                        dramaGrid
                    }
                }
                .padding(.vertical, 10)
                .padding(.bottom, 20)
            }
            .background { ScreenBackdrop() }
            .navigationTitle("短剧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task { await load() }
            .appNavigationDestination(item: $selectedMedia) { media in
                if let plugin = selectedPlugin {
                    ShortDramaFeedView(media: media, plugin: plugin)
                }
            }
            .sheet(isPresented: $showingPlugins) { PluginManagerView() }
        }
    }

    private var pluginPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pluginChip(id: nil, name: "全部")
                ForEach(shortDramaPlugins) { plugin in
                    pluginChip(id: plugin.id, name: plugin.manifest.name)
                }
            }
            .padding(.horizontal, DSLayout.gutter)
        }
    }

    private func pluginChip(id: String?, name: String) -> some View {
        let isOn = selectedPluginId == id
        return Button { selectedPluginId = id } label: {
            Text(name)
                .font(.system(size: 13, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Palette.onAccent : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    if isOn {
                        Capsule().fill(Palette.accent)
                    } else {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.6))
                    }
                }
        }
        .buttonStyle(LiftButtonStyle())
    }

    private var dramaGrid: some View {
        LazyVGrid(columns: DSLayout.posterColumns, spacing: DSLayout.gridRowSpacing) {
            ForEach(visibleItems) { item in
                Button {
                    selectedPlugin = shortDramaPlugins.first(where: { $0.id == item.pluginId })
                    selectedMedia = item
                } label: {
                    PosterCardView(
                        item: item,
                        width: 110,
                        height: 156,
                        progress: mediaStore.progressFraction(for: item.id)
                    )
                }
                .buttonStyle(LiftButtonStyle())
            }
        }
        .padding(.horizontal, DSLayout.gutter)
    }

    /// Listing fans out to every plugin and each call is bounded, but
    /// the chain as a whole is not; cap it at 30 s so a slow plugin
    /// fails visibly with a retry instead of spinning forever.
    /// `withTimeout` is a real race (first result wins), so the cap
    /// holds even when a plugin call ignores cancellation — the old
    /// hand-rolled timer only cancelled the work and then still
    /// awaited it, so a stuck call left the tab on skeletons forever.
    private func load() async {
        listing.bind(to: pluginManager)
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        guard !shortDramaPlugins.isEmpty else { return }
        do {
            try await withTimeout(seconds: 30) {
                await listing.load(kind: .shortDrama)
            }
        } catch {
            if listing.items.isEmpty {
                loadError = "加载超时（30 秒），可能是某个插件的源太慢，点右上角刷新重试。"
            }
            return
        }
        if listing.items.isEmpty {
            loadError = listing.lastError ?? "这些源没有返回内容，可能是插件需要登录或暂时不可用。"
        }
    }
}

// MARK: - Short drama feed (vertical swipe)

/// Full-screen vertical feed: one episode per page, swipe up/down to
/// move. Only the visible page plays; the next page's KSPlayer engine
/// is prebuilt while the current one plays, so swiping up never waits
/// on decoder start-up. Double-tap to like, tap the title for the
/// episode list.
struct ShortDramaFeedView: View {
    let media: MediaItem
    let plugin: InstalledPlugin

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore

    @State private var episodes: [PluginEpisode] = []
    @State private var currentIndex = 0
    @State private var liked: Set<String> = []
    @State private var followed: Set<String> = []
    @State private var showingEpisodes = false
    @State private var isLoading = false
    @State private var loadError: String?
    /// PluginEpisode ids whose play URL is being resolved right now.
    @State private var resolvingEpisodeIds: Set<String> = []
    /// PluginEpisode ids whose last play-URL resolution failed. The page
    /// shows a retry for these instead of sitting on black.
    @State private var failedPlayURLs: Set<String> = []

    /// Standby engine for the next episode, built while the current
    /// page plays. At most one is kept alive; it is handed to the page
    /// when the user swipes to it, or shut down when it goes stale.
    @State private var preloadedEngine: KSPlayerEngine?
    @State private var preloadedEpisodeId: String?
    @State private var preloadTask: Task<Void, Never>?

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
        ZStack {
            if episodes.isEmpty {
                emptyState
            } else {
                    TabView(selection: $currentIndex) {
                        ForEach(windowRange, id: \.self) { index in
                            ShortDramaPage(
                                episode: episodes[index],
                                prebuiltEngine: preloadedEpisodeId == episodes[index].id ? preloadedEngine : nil,
                                onPrebuiltEngineTaken: { [index] in
                                    if preloadedEpisodeId == episodes[index].id {
                                        preloadedEngine = nil
                                        preloadedEpisodeId = nil
                                    }
                                },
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
                                },
                                isResolving: resolvingEpisodeIds.contains(episodes[index].id),
                                didFailResolve: failedPlayURLs.contains(episodes[index].id),
                                onRetryPlay: { [index] in retryPlayURL(for: episodes[index].id) },
                            )
                            .id(episodes[index].id)
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .ignoresSafeArea()
                }
            }
        .navigationTitle(media.title)
        .navigationBarTitleDisplayMode(.inline)
        .appOnChange(of: currentIndex) { _, newValue in
            resolveStreams(around: newValue)
            schedulePreload(after: newValue)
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

    private var emptyState: some View {
        VStack(spacing: 12) {
            if isLoading {
                ProgressView()
                Text("正在加载选集…").foregroundStyle(.secondary)
            } else if let loadError {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(loadError)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Button("重试") { Task { await load() } }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Palette.accent, in: Capsule())
                    .padding(.top, 6)
            } else {
                Image(systemName: "film.stack")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("这部剧还没有集数")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("插件没有返回集数，可能是内容已下架或需要登录。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
    }

    /// Load this drama's episodes, then show them right away: the
    /// stream URLs resolve in the background (see `resolveStreams`),
    /// so a slow `play` no longer holds the whole feed behind a
    /// spinner — the old code awaited the first three URLs one by one
    /// before showing anything.
    @MainActor
    private func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        mediaStore.recordView(media)
        do {
            var loaded = try await withTimeout(seconds: 30) {
                try await pluginManager.episodes(id: media.id, on: plugin)
            }
            guard !loaded.isEmpty else {
                loadError = "这部剧没有返回集数，可能是插件需要登录或内容已下架。"
                episodes = []
                return
            }
            if loaded.count > feedEpisodeLimit {
                loaded = Array(loaded.prefix(feedEpisodeLimit))
            }
            episodes = loaded
            currentIndex = 0
            resolveStreams(around: 0)
            schedulePreload(after: 0)
        } catch {
            loadError = error.localizedDescription
            episodes = []
        }
    }

    /// Build the next episode's engine in the background once the
    /// current page has settled (400 ms), so the swipe lands on a
    /// player that is already open. A stale standby engine — e.g. the
    /// user swiped past it — is shut down instead of kept alive.
    @MainActor
    private func schedulePreload(after index: Int) {
        preloadTask?.cancel()
        preloadTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, currentIndex == index else { return }
            preloadNext(after: index)
        }
    }

    @MainActor
    private func preloadNext(after index: Int) {
        let next = index + 1
        guard episodes.indices.contains(next) else { return }
        let episode = episodes[next]
        if preloadedEpisodeId == episode.id { return }
        if let old = preloadedEngine { old.shutdown() }
        preloadedEngine = nil
        preloadedEpisodeId = nil
        guard let url = episode.playURL, isPlayableStreamURL(url) else { return }
        preloadedEngine = KSPlayerEngine(url: url, autoPlay: false)
        preloadedEpisodeId = episode.id
    }

    /// Resolve streams for the visible page and the next few, so swiping
    /// up never lands on a page that is still without a URL. Failures
    /// are recorded (not swallowed): the page shows a retry for them
    /// instead of sitting on black. Every resolution is capped at 20 s
    /// through the real-race `withTimeout`, so the task always finishes
    /// and the episode always leaves `resolvingEpisodeIds` — a stuck
    /// resolution used to leave the page on a black spinner forever
    /// with a retry button that could never fire.
    @MainActor
    private func resolveStreams(around index: Int) {
        guard !episodes.isEmpty, episodes.indices.contains(index) else { return }
        let upper = min(index + 3, episodes.count - 1)
        guard index <= upper else { return }
        for position in index...upper where episodes[position].playURL == nil {
            let episodeId = episodes[position].id
            guard !resolvingEpisodeIds.contains(episodeId) else { continue }
            resolvingEpisodeIds.insert(episodeId)
            Task { @MainActor in
                defer { resolvingEpisodeIds.remove(episodeId) }
                guard !episodes.contains(where: { $0.id == episodeId && $0.playURL != nil }) else { return }
                guard let url = try? await withTimeout(seconds: 20, operation: {
                    try await pluginManager.playURL(episodeId: episodeId, on: plugin)
                }) else {
                    failedPlayURLs.insert(episodeId)
                    return
                }
                failedPlayURLs.remove(episodeId)
                if let slot = episodes.firstIndex(where: { $0.id == episodeId }) {
                    episodes[slot].playURL = url
                }
            }
        }
    }

    /// Retry one episode's play-URL resolution from the page's retry button.
    /// The stored URL is cleared first: a retry must re-resolve instead
    /// of skipping the episode because it already carries an address
    /// (e.g. one the player cannot open).
    private func retryPlayURL(for episodeId: String) {
        failedPlayURLs.remove(episodeId)
        if let slot = episodes.firstIndex(where: { $0.id == episodeId }) {
            episodes[slot].playURL = nil
        }
        resolveStreams(around: currentIndex)
    }
}

// MARK: - One page of the feed

struct ShortDramaPage: View {
    var episode: PluginEpisode
    /// Engine the feed prebuilt for this episode, if it is still
    /// waiting to be adopted. Nil once taken or superseded.
    var prebuiltEngine: KSPlayerEngine?
    var onPrebuiltEngineTaken: () -> Void = {}
    var isActive: Bool
    var isLiked: Bool
    var isFollowed: Bool
    var onLike: () -> Void
    var onFollow: () -> Void
    var onShowEpisodes: () -> Void
    var onAdvance: (() -> Void)? = nil
    var isResolving = false
    var didFailResolve = false
    var onRetryPlay: () -> Void = {}

    @State private var engine: KSPlayerEngine?
    @State private var showUI = true
    @State private var isLongPressing = false
    /// True when the episode carries an address the player cannot
    /// open at all (not http/https/file). Without this the page is a
    /// bare black rectangle with no text and no retry — the address
    /// resolves "fine" but no engine is ever attached.
    @State private var unplayableURL = false
    @StateObject private var gestureState = PlayerGestureState()
    @ObservedObject private var settings = PlaybackSettingsStore.shared

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let engine {
                // Same KSPlayer surface as the full player, so the feed and the
                // detail page decode and render through one engine.
                MSPKSPlayerSurface(engine: engine)
                    .ignoresSafeArea()
                    .onAppear { if isActive { engine.play() } }
            } else {
                Color.black
                // A page with no engine yet is a black rectangle; say
                // why, and offer a retry when resolution failed, instead
                // of leaving the user on a bare black screen.
                if isResolving {
                    VStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("正在取播放地址…")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if didFailResolve {
                    VStack(spacing: 10) {
                        Text("取不到播放地址")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Button("重试") { onRetryPlay() }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.white, in: Capsule())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if unplayableURL {
                    VStack(spacing: 10) {
                        Text("这个地址播不了")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("插件给的地址格式当前播放器打不开。")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                        Button("重试") { unplayableURL = false; onRetryPlay() }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.white, in: Capsule())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            // A playback failure (decode error, watchdog timeout, or an
            // address that ends without a frame) used to leave the page
            // on black with no message. The engine records it; show it
            // with a retry instead.
            if let engine {
                FeedEngineErrorOverlay(engine: engine) {
                    engine.retryAfterFailure()
                }
            }

            // Right-hand action rail.
            if showUI {
                VStack(spacing: 20) {
                    Button(action: onLike) {
                        actionIcon(systemName: isLiked ? "heart.fill" : "heart",
                                   tint: isLiked ? .red : .white)
                    }
                    .modifier(SelectionHapticsModifier(trigger: isLiked))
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
                engine?.rate = pressing ? 2.0 : Float(settings.preferences.speed)
            },
            onBrightnessChanged: { _ in },
            onVolumeChanged: { _ in },
            onPinchToggle: { }
        )
        .onTapGesture { showUI.toggle() }
        .onAppear {
            attachIfPossible()
        }
        // End of an episode: advance when auto-play-next is on, otherwise
        // replay while the page stays visible.
        .onDisappear {
            engine?.pause()
            engine?.shutdown()
            engine = nil
        }
        // Plugins that resolve streams on `play` (i短剧) fill the URL in after
        // the page is on screen; attach the engine then.
        .appOnChange(of: episode.playURL) { _, _ in
            attachIfPossible()
        }
        .appOnChange(of: isActive) { _, active in
            if active { engine?.play() } else { engine?.pause() }
        }
    }

    private func attachEngine(_ url: URL) {
        guard isPlayableStreamURL(url) else { return }
        adoptEngine(KSPlayerEngine(url: url, autoPlay: isActive))
    }

    /// Attach an engine for the episode's address if one is available:
    /// take a prebuilt standby engine, build one for a playable URL,
    /// or flag an unopenable address instead of leaving the page on
    /// bare black. Called from `onAppear` and whenever the resolved
    /// URL arrives or changes.
    private func attachIfPossible() {
        guard engine == nil else { return }
        if let prebuilt = prebuiltEngine {
            onPrebuiltEngineTaken()
            adoptEngine(prebuilt)
            if isActive { prebuilt.play() }
            return
        }
        guard let url = episode.playURL else { return }
        if isPlayableStreamURL(url) {
            unplayableURL = false
            attachEngine(url)
        } else {
            unplayableURL = true
        }
    }

    /// Take ownership of an engine — either one just built here, or
    /// the standby engine the feed prebuilt for this episode.
    private func adoptEngine(_ engine: KSPlayerEngine) {
        engine.endHandler = { [weak engine] in
            guard let engine else { return }
            if self.settings.preferences.autoPlayNext, let onAdvance = self.onAdvance {
                onAdvance()
            } else {
                engine.seek(toSeconds: 0)
                if self.isActive { engine.play() }
            }
        }
        self.engine = engine
    }

    private func skip(by seconds: Double) {
        guard let engine else { return }
        let target = max(0, engine.currentTime + seconds)
        engine.seek(toSeconds: target)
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

// MARK: - Feed playback-failure overlay

/// Shows the engine's recorded failure (decode error, stall-watchdog
/// timeout, or an address that ends without a frame) on top of a feed
/// page, with a retry. Observes the engine so the card appears as
/// soon as the failure lands; without this the page stays black and
/// the user has no way out except swiping away.
private struct FeedEngineErrorOverlay: View {
    @ObservedObject var engine: KSPlayerEngine
    var onRetry: () -> Void

    var body: some View {
        if let failure = engine.failure {
            VStack(spacing: 10) {
                Text("播不了")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(failure)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                Button("重试") { onRetry() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.white, in: Capsule())
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - PluginEpisode list sheet

struct EpisodeListSheet: View {
    var episodes: [PluginEpisode]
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
// MARK: - Like haptics (iOS 17+ only)
//
// `sensoryFeedback(_:trigger:)` needs iOS 17, but the app still runs on
// iOS 16.2, so the feedback is applied through this modifier, which
// does nothing on older systems.
private struct SelectionHapticsModifier: ViewModifier {
    var trigger: Bool

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.sensoryFeedback(.selection, trigger: trigger)
        } else {
            content
        }
    }
}

// MARK: - Stream URL guard

/// Only hand the native player URLs it can open. A plugin that returns
/// a custom-scheme or relative "URL" would otherwise reach FFmpeg, which
/// must never see a stream address it cannot parse.
private func isPlayableStreamURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased() else { return false }
    return scheme == "http" || scheme == "https" || scheme == "file"
}
