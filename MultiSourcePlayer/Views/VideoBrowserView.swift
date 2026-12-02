// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Video browser (wall + detail)
//
// One page for plugin and TVBox video: a wide rail of TVBox latest
// titles on top, then videos from installed plugins as an adaptive
// poster wall. The app bundles no video any more, so an empty wall
// guides the user to add a plugin or a source instead of showing
// demo content.

struct VideoBrowserView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var tvBoxManager: TVBoxManager
    @StateObject private var listing = ListingService()

    @State private var selected: MediaItem?
    @State private var categories: [SourceCategory] = []
    @State private var selectedCategory = "all"
    @State private var sortOrder: HomeSortOrder = .newest
    @State private var tvBoxItems: [MediaItem] = []
    /// Front-page titles per TVBox config id, filled in as each site
    /// answers. The rail shows one source or the merge of all of them.
    @State private var tvBoxBySource: [String: [MediaItem]] = [:]
    /// Nil = 全部源. Tapping a source chip switches the rail to that
    /// source's own front page (and, for JS sites, its categories).
    @State private var selectedSourceId: String?
    /// Categories of the selected JS source (`spider home` → class list).
    @State private var sourceCategories: [SourceCategory] = []
    @State private var selectedSourceCategory = "all"
    /// Category pages per "configId/categoryId", so switching back
    /// does not re-fetch.
    @State private var categoryItems: [String: [MediaItem]] = [:]
    /// True while any site's front page is still outstanding.
    @State private var tvBoxLoading = false

    private var selectedSourceName: String? {
        guard let selectedSourceId else { return nil }
        return tvBoxManager.configs.first(where: { $0.id == selectedSourceId })?.name
    }

    private var filteredPluginItems: [MediaItem] {
        sortItems(listing.items)
    }

    private func sortItems(_ items: [MediaItem]) -> [MediaItem] {
        switch sortOrder {
        case .newest:
            return items.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        case .title:
            return items.sorted { $0.title < $1.title }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DSLayout.sectionSpacing) {
                    if !tvBoxManager.configs.isEmpty {
                        sourcePicker
                    }

                    if selectedSourceId != nil, !sourceCategories.isEmpty {
                        sourceCategoryPicker
                    }

                    if !tvBoxItems.isEmpty {
                        tvBoxRail
                    } else if tvBoxLoading {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在加载 TVBox 源…")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, DSLayout.gutter)
                    }

                    if !categories.isEmpty {
                        categoryPicker
                    }

                    pluginWall
                }
                .padding(.vertical, 10)
                .padding(.bottom, 20)
            }
            .background { ScreenBackdrop() }
            .navigationTitle("视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(HomeSortOrder.allCases, id: \.self) { order in
                            Button(order.displayName) { sortOrder = order }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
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

    /// Titles pulled straight from the user's TVBox cinema sites, newest first.
    private var tvBoxRail: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            SectionHeaderView(title: selectedSourceName.map { "\($0) 最新" } ?? "TVBox 最新")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSLayout.cardSpacing) {
                    ForEach(tvBoxItems) { item in
                        Button { selected = item } label: {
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
        }
    }

    /// Source chips: 全部 plus one chip per enabled TVBox config
    /// (the 4 imported JS sites and any CMS source). Before this the
    /// rail merged every site into one anonymous "TVBox 最新" list
    /// with no way to look at one source alone.
    private var sourcePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sourceChip(id: nil, name: "全部")
                ForEach(tvBoxManager.configs.filter(\.isEnabled)) { config in
                    sourceChip(id: config.id, name: config.name)
                }
            }
            .padding(.horizontal, DSLayout.gutter)
        }
    }

    private func sourceChip(id: String?, name: String) -> some View {
        let isOn = selectedSourceId == id
        return Button {
            selectSource(id)
        } label: {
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
        .buttonStyle(LiftButtonStyle(scale: 0.94))
    }

    /// Categories of the selected JS source, from its spider `home`.
    private var sourceCategoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sourceCategoryChip(id: "all", name: "全部")
                ForEach(sourceCategories) { category in
                    sourceCategoryChip(id: category.id, name: category.name)
                }
            }
            .padding(.horizontal, DSLayout.gutter)
        }
    }

    private func sourceCategoryChip(id: String, name: String) -> some View {
        let isOn = selectedSourceCategory == id
        return Button {
            selectSourceCategory(id)
        } label: {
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
        .buttonStyle(LiftButtonStyle(scale: 0.94))
    }

    private func selectSource(_ id: String?) {
        selectedSourceId = id
        selectedSourceCategory = "all"
        sourceCategories = []
        refreshDisplayedTVBoxItems()
        guard let id,
              let config = tvBoxManager.configs.first(where: { $0.id == id }),
              config.kind == .js else { return }
        Task {
            sourceCategories = await TVBoxSpiderClient.shared.categories(config: config)
        }
    }

    private func selectSourceCategory(_ id: String) {
        selectedSourceCategory = id
        if id == "all" {
            refreshDisplayedTVBoxItems()
            return
        }
        guard let sourceId = selectedSourceId,
              let config = tvBoxManager.configs.first(where: { $0.id == sourceId }) else { return }
        let key = "\(sourceId)/\(id)"
        if let cached = categoryItems[key] {
            tvBoxItems = cached
            return
        }
        Task {
            let items: [MediaItem]
            if config.kind == .js {
                items = await TVBoxSpiderClient.shared.category(config: config, id: id)
            } else {
                items = []
            }
            categoryItems[key] = items
            if selectedSourceId == sourceId, selectedSourceCategory == id {
                tvBoxItems = items
            }
        }
    }

    /// Recompute the rail from the per-source cache and the current
    /// source/category selection.
    private func refreshDisplayedTVBoxItems() {
        if let selectedSourceId {
            if selectedSourceCategory == "all" {
                tvBoxItems = tvBoxBySource[selectedSourceId] ?? []
            } else {
                tvBoxItems = categoryItems["\(selectedSourceId)/\(selectedSourceCategory)"] ?? []
            }
            return
        }
        var merged: [MediaItem] = []
        for config in tvBoxManager.configs where config.isEnabled {
            merged += tvBoxBySource[config.id] ?? []
        }
        var seen = Set<String>()
        tvBoxItems = merged.filter { seen.insert($0.pluginId + "/" + $0.id).inserted }
    }

    private var pluginWall: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            Text("插件视频")
                .font(.system(size: 21, weight: .semibold))
                .padding(.horizontal, DSLayout.gutter)

            if listing.isLoading && listing.items.isEmpty {
                SkeletonPosterGridView(count: 6)
            } else if filteredPluginItems.isEmpty {
                EmptyStateView(
                    icon: "square.grid.2x2",
                    title: "还没有视频",
                    message: "安装一个提供视频的插件或添加视频源后，这里会出现内容。本应用不带任何演示视频。"
                )
            } else {
                LazyVGrid(columns: DSLayout.posterColumns, spacing: DSLayout.gridRowSpacing) {
                    ForEach(filteredPluginItems) { item in
                        Button { selected = item } label: {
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
            .padding(.horizontal, DSLayout.gutter)
        }
    }

    private func categoryChip(id: String, name: String) -> some View {
        let isOn = selectedCategory == id
        return Button {
            selectedCategory = id
            Task { await listing.load(kind: .video, category: id) }
        } label: {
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
        .buttonStyle(LiftButtonStyle(scale: 0.94))
    }

    private func load() async {
        listing.bind(to: pluginManager)
        await listing.load(kind: .video)
        var all: [SourceCategory] = []
        for plugin in pluginManager.enabledPlugins where plugin.manifest.kinds.contains(.video) {
            all.append(contentsOf: (try? await pluginManager.categories(on: plugin)) ?? [])
        }
        categories = all
        await loadTVBoxLatest()
    }

    /// Ask every enabled TVBox site for its front page, in parallel,
    /// and show each site's titles as soon as they arrive. The old
    /// code awaited the sites one by one — a cold spider takes up to
    /// 80 s (fetch the script, init, then `homeVod`) — so one slow
    /// site stalled the whole rail. The whole pass is capped at 30 s;
    /// whatever has not answered by then simply stays out until the
    /// user refreshes, and the rail keeps what did arrive.
    private func loadTVBoxLatest() async {
        let configs = tvBoxManager.configs.filter(\.isEnabled)
        guard !configs.isEmpty else { return }
        tvBoxLoading = true
        defer { tvBoxLoading = false }
        do {
            try await withTimeout(seconds: 30) {
                await withTaskGroup(of: (String, [MediaItem]).self) { group in
                    for config in configs {
                        group.addTask {
                            let items: [MediaItem]
                            switch config.kind {
                            case .cms:
                                let site = TVBoxSite(name: config.name, api: config.apiURL, searchable: true, ext: config.ext)
                                items = await TVBoxCMSClient.latest(site: site, configId: config.id, limit: 12)
                            case .js:
                                items = await TVBoxSpiderClient.shared.latest(config: config, limit: 12)
                            case .t4, .python:
                                items = []
                            }
                            return (config.id, items)
                        }
                    }
                    for await (configId, items) in group {
                        tvBoxBySource[configId] = items
                        refreshDisplayedTVBoxItems()
                    }
                }
            }
        } catch {
            // Timeout: keep whatever arrived; the rail shows it.
        }
        refreshDisplayedTVBoxItems()
    }
}

// MARK: - Video detail

/// 映匣-style detail page: full-bleed key art under the toolbar, poster
/// and meta beside the title, one prominent play action, and the episode
/// list as a wall of glass cells.
struct VideoDetailView: View {
    var item: MediaItem

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var downloadManager: DownloadManager
    @EnvironmentObject private var tvBoxManager: TVBoxManager
    @State private var episodes: [Episode] = []
    /// The episode the player sheet is showing, and the address it is
    /// playing. Presentation is driven by `isPlayerPresented` alone,
    /// NOT by the episode value: `.sheet(item:)` dismisses and
    /// re-presents every time the bound item changes, so switching
    /// episodes (or an auto-advance) used to visibly close and reopen
    /// the player in a loop. With a boolean presentation the sheet
    /// stays open and only the address swaps.
    @State private var playingEpisode: Episode?
    @State private var playingURL: URL?
    @State private var isPlayerPresented = false
    /// Resolution failure for the episode the player is waiting on
    /// (shown in the sheet instead of a blank page).
    @State private var playerResolveError: String?
    @State private var playingOfflineURL: URL?
    /// Headers resolved per episode id (Referer/UA from a spider
    /// `play` answer), so the play button, the first-episode
    /// prefetch and the in-player episode switch share them.
    @State private var playHeadersByEpisode: [String: [String: String]] = [:]
    @State private var errorMessage: String?
    @State private var showingSourcePicker = false
    @State private var pickedSource: MediaItem?
    /// Episode id whose play URL is being resolved right now, so the
    /// cell can show a spinner instead of silently doing nothing.
    @State private var resolvingEpisodeId: String?
    /// True while the episode list itself is still loading. The detail
    /// page used to show nothing at all in this window — no spinner,
    /// no text — so a slow source looked like a dead page.
    @State private var isLoadingEpisodes = false

    private var ratingBinding: Binding<Int> {
        Binding(
            get: { mediaStore.rating(for: item.id) },
            set: { mediaStore.setRating($0, for: item) }
        )
    }

    private var resumeFraction: Double? {
        mediaStore.progressFraction(for: item.id)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                hero

                VStack(alignment: .leading, spacing: 16) {
                    titleBlock
                    actionRow
                    if let description = item.description {
                        Text(description)
                            .font(.system(size: 14))
                            .foregroundStyle(.primary.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    tagsRow
                    ratingRow
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(.red)
                    }
                    episodeSection
                }
                .padding(.horizontal, DSLayout.gutter)
                .padding(.bottom, 28)
            }
        }
        .background { ScreenBackdrop() }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadEpisodes() }
        .sheet(isPresented: $isPlayerPresented) {
            playerSheet
        }
        .sheet(isPresented: $showingSourcePicker) {
            SourceSwitchSheet(item: item) { picked in
                showingSourcePicker = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    pickedSource = picked
                }
            }
        }
        .navigationDestination(item: $pickedSource) { picked in
            VideoDetailView(item: picked)
        }
    }

    /// The player sheet. Presentation is boolean-driven
    /// (`isPlayerPresented`); the content only depends on which
    /// episode/address is current, so switching episodes swaps the
    /// player's address in place instead of closing and reopening
    /// the sheet. While an episode's address is still resolving, the
    /// sheet shows a spinner (or the resolution error with a retry)
    /// instead of a blank page.
    @ViewBuilder
    private var playerSheet: some View {
        if let episode = playingEpisode, let url = playingOfflineURL ?? playingURL {
            NavigationStack {
                VideoPlayerView(
                    url: url,
                    title: episode.title,
                    headers: playHeadersByEpisode[episode.id] ?? [:],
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
                    currentEpisodeId: episode.id,
                    onSelectEpisode: { next in
                        selectEpisodeInPlayer(next)
                    },
                    switchSourceItem: item,
                    onSwitchSource: { plugin, newEpisode in
                        Task { await switchTo(plugin: plugin, episode: newEpisode) }
                    },
                    onPickSource: { picked in
                        // Leave the player first, then push the new
                        // source's detail page (give the sheet time to
                        // dismiss so the push lands).
                        isPlayerPresented = false
                        playingOfflineURL = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            pickedSource = picked
                        }
                    }
                )
            }
            .onDisappear { playingOfflineURL = nil }
        } else if let episode = playingEpisode {
            NavigationStack {
                VStack(spacing: 14) {
                    if let playerResolveError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.yellow)
                        Text("取不到播放地址")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(playerResolveError)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                        Button("重试") { selectEpisodeInPlayer(episode) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Palette.accent, in: Capsule())
                        Button("关闭") { isPlayerPresented = false }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                    } else {
                        ProgressView().tint(.white)
                        Text("正在取播放地址…")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                        Button("取消") { isPlayerPresented = false }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.ignoresSafeArea())
                .navigationTitle(episode.title)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    // MARK: - Pieces

    private var hero: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                PosterArtworkView(item: item, width: geo.size.width, height: 280)
                    .blur(radius: 1)
                    .overlay(Color.black.opacity(0.12))
                LinearGradient(
                    colors: [.black.opacity(0.5), .clear, Palette.canvas],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: 280)
            .clipped()
        }
        .frame(height: 280)
    }

    private var titleBlock: some View {
        HStack(alignment: .top, spacing: 14) {
            PosterArtworkView(item: item, width: 96, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.6)
                }
                .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                if let author = item.author {
                    Text(author)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary.opacity(0.6))
                }
                Text(metaText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
                if !episodes.isEmpty {
                    Text("共 \(episodes.count) 个可播放条目")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.56))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                playFirst()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "play.fill")
                    Text(primaryActionTitle)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(LiftButtonStyle())

            iconAction(
                mediaStore.isFavorite(item) ? "heart.fill" : "heart",
                active: mediaStore.isFavorite(item)
            ) { mediaStore.toggleFavorite(item) }
            .sensoryFeedback(.selection, trigger: mediaStore.isFavorite(item))

            iconAction(
                mediaStore.isInWatchlist(item) ? "bookmark.fill" : "bookmark",
                active: mediaStore.isInWatchlist(item)
            ) { mediaStore.toggleWatchlist(item) }
            .sensoryFeedback(.selection, trigger: mediaStore.isInWatchlist(item))

            iconAction("arrow.triangle.swap", active: false) {
                showingSourcePicker = true
            }

            if let firstURL = episodes.first?.playURL {
                ShareLink(item: firstURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(.ultraThinMaterial)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Palette.hairline, lineWidth: 0.6)
                                )
                        }
                }
                .buttonStyle(LiftButtonStyle())
            }
        }
    }

    private func iconAction(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(active ? Palette.rose : .primary)
                .frame(width: 44, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Palette.hairline, lineWidth: 0.6)
                        )
                }
        }
        .buttonStyle(LiftButtonStyle())
    }

    private var tagsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(item.tags, id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            Capsule()
                                .fill(.ultraThinMaterial)
                                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.6))
                        }
                }
            }
        }
    }

    private var ratingRow: some View {
        HStack(spacing: 10) {
            StarRatingView(rating: ratingBinding)
            Text("我的评分")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.primary.opacity(0.56))
            if let progress = mediaStore.progress(for: item.id), progress.position > 0 {
                Spacer(minLength: 8)
                Text("上次看到 \(Int(progress.position / 60)) 分")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
            }
        }
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoadingEpisodes && episodes.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载选集…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
            if !episodes.isEmpty {
                Text("选集")
                    .font(.system(size: 17, weight: .semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(episodes) { episode in
                        episodeCell(episode)
                    }
                }
            }
        }
    }

    private func episodeCell(_ episode: Episode) -> some View {
        HStack(spacing: 8) {
            Button {
                play(episode)
            } label: {
                HStack(spacing: 6) {
                    Text(episodeTitle(episode))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 12)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if resolvingEpisodeId == episode.id {
                ProgressView().controlSize(.mini)
                    .padding(.trailing, 10)
            }
            downloadButton(for: episode)
                .padding(.trailing, 10)
        }
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.6)
                )
        }
    }

    /// Download / offline-play button for one episode.
    @ViewBuilder
    private func downloadButton(for episode: Episode) -> some View {
        if downloadManager.isDownloaded(episodeId: episode.id) {
            Button {
                playingOfflineURL = downloadManager.localURL(forEpisodeId: episode.id)
                playingEpisode = episode
                playingURL = nil
                playerResolveError = nil
                isPlayerPresented = true
                mediaStore.recordView(item)
            } label: {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.teal)
            }
            .buttonStyle(.plain)
        } else if downloadManager.activeDownloads.contains(episode.id) {
            HStack(spacing: 3) {
                ProgressView().controlSize(.mini)
                if let fraction = downloadManager.progress[episode.id] {
                    Text("\(Int(fraction * 100))%")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } else {
            Button {
                downloadManager.download(episode: episode, title: "\(item.title) · \(episode.title)")
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(episode.playURL == nil)
        }
    }

    // MARK: - Behaviour

    private var primaryActionTitle: String {
        if resumeFraction != nil { return "继续播放" }
        return episodes.count > 1 ? "播放第 1 集" : "播放"
    }

    private var metaText: String {
        var parts: [String] = []
        if let year = item.updatedAt.map({ Calendar.current.component(.year, from: $0) }) {
            parts.append(String(year))
        }
        if let count = item.episodeCount { parts.append("\(count) 集") }
        if let count = item.chapterCount { parts.append("\(count) 话") }
        if let rating = item.rating { parts.append(String(format: "★ %.1f", rating)) }
        return parts.joined(separator: " · ")
    }

    private func episodeTitle(_ episode: Episode) -> String {
        if episodes.count <= 1 { return episode.title }
        return "第 \(episode.index + 1) 集"
    }

    private func playFirst() {
        if let progress = mediaStore.progress(for: item.id),
           let episodeId = progress.episodeId,
           let resume = episodes.first(where: { $0.id == episodeId }) {
            play(resume)
            return
        }
        if let first = episodes.first { play(first) }
    }

    private func play(_ episode: Episode) {
        // Most episodes already carry a URL (prefetched above); when one
        // does not, resolve it first instead of opening a player that
        // has nothing to play.
        if episode.playURL != nil {
            present(episode)
            return
        }
        guard resolvingEpisodeId == nil else { return }
        resolvingEpisodeId = episode.id
        Task {
            defer { resolvingEpisodeId = nil }
            do {
                let (url, headers) = try await resolvePlayURL(for: episode)
                var resolved = episode
                resolved.playURL = url
                playHeadersByEpisode[episode.id] = headers
                if let slot = episodes.firstIndex(where: { $0.id == episode.id }) {
                    episodes[slot].playURL = url
                }
                present(resolved)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Resolve one episode to a playable URL plus the request headers
    /// its stream needs, or throw with a user-facing message. Shared
    /// by the play button and in-player episode switching so both
    /// paths behave the same.
    private func resolvePlayURL(for episode: Episode) async throws -> (URL, [String: String]) {
        if let url = episode.playURL {
            return (url, playHeadersByEpisode[episode.id] ?? [:])
        }
        // TVBox JS sources resolve through the spider runtime, not a
        // plugin: the episode's play address lives in the client's
        // cache from `detail`.
        if item.pluginId.hasPrefix("tvbox:") {
            let configId = String(item.pluginId.dropFirst("tvbox:".count))
            guard let config = tvBoxManager.configs.first(where: { $0.id == configId }),
                  config.kind == .js else {
                throw PluginError.invalidResponse("这个源暂不支持播放。")
            }
            let resolution: TVBoxSpiderClient.PlayResolution
            do {
                resolution = try await withTimeout(seconds: 45) {
                    await TVBoxSpiderClient.shared.resolvePlay(config: config, episode: episode)
                }
            } catch {
                throw PluginError.callTimedOut("取播放地址超时（45 秒），请重试或换个源试试。")
            }
            switch resolution {
            case .direct(let url, let headers):
                return (url, headers)
            case .unsupported(let reason):
                throw PluginError.invalidResponse(reason)
            case .unavailable:
                throw PluginError.invalidResponse("取不到这一集的播放地址，请换个源试试。")
            }
        }
        guard let plugin = pluginManager.enabledPlugins.first(where: { $0.id == item.pluginId }) else {
            throw PluginError.invalidResponse("提供该内容的插件未启用。")
        }
        guard let url = try? await withTimeout(seconds: 20, operation: {
            try await pluginManager.playURL(episodeId: episode.id, on: plugin)
        }) else {
            throw PluginError.invalidResponse("取不到这一集的播放地址，请换个源试试。")
        }
        return (url, [:])
    }

    /// Switch the open player to another episode. The sheet stays open
    /// (presentation is boolean-driven); only the address swaps. An
    /// episode without an address resolves first — the sheet shows
    /// "正在取播放地址…" meanwhile, and the resolution error with a
    /// retry if it fails, instead of a blank player.
    private func selectEpisodeInPlayer(_ next: Episode) {
        playingOfflineURL = nil
        playingEpisode = next
        playerResolveError = nil
        if let url = next.playURL {
            playingURL = url
            return
        }
        playingURL = nil
        Task {
            do {
                let (url, headers) = try await resolvePlayURL(for: next)
                playHeadersByEpisode[next.id] = headers
                if let slot = episodes.firstIndex(where: { $0.id == next.id }) {
                    episodes[slot].playURL = url
                }
                // Only adopt if the user is still on this episode.
                if playingEpisode?.id == next.id { playingURL = url }
            } catch {
                if playingEpisode?.id == next.id { playerResolveError = error.localizedDescription }
            }
        }
    }

    private func present(_ episode: Episode) {
        playingOfflineURL = nil
        playingEpisode = episode
        playingURL = episode.playURL
        playerResolveError = nil
        isPlayerPresented = true
        mediaStore.recordView(item)
    }

    /// Switch playback to another source's episode for the same title,
    /// resolving its play URL first when the episode carries none.
    private func switchTo(plugin: InstalledPlugin, episode: Episode) async {
        if episode.playURL != nil {
            await MainActor.run {
                playingEpisode = episode
                playingURL = episode.playURL
                playerResolveError = nil
            }
            return
        }
        guard let url = try? await withTimeout(seconds: 20, operation: {
            try await pluginManager.playURL(episodeId: episode.id, on: plugin)
        }) else { return }
        var resolved = episode
        resolved.playURL = url
        await MainActor.run {
            playingEpisode = resolved
            playingURL = url
            playerResolveError = nil
        }
    }

    private func loadEpisodes() async {
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        // TVBox items are addressed as `tvbox:<configId>`; the site id
        // is the MediaItem id, so detail is one MacCMS call.
        if item.pluginId.hasPrefix("tvbox:") {
            let configId = String(item.pluginId.dropFirst("tvbox:".count))
            guard let config = tvBoxManager.configs.first(where: { $0.id == configId }) else {
                errorMessage = "提供该内容的 TVBox 源已被删除。"
                return
            }
            guard config.kind == .cms || config.kind == .js else {
                errorMessage = "这个源暂不支持播放。"
                return
            }
            if config.kind == .js {
                // Cold spider + `detail` can run past a minute; cap the
                // whole wait so the page fails visibly instead of
                // showing an empty episode list forever.
                do {
                    episodes = try await withTimeout(seconds: 45) {
                        await TVBoxSpiderClient.shared.episodes(config: config, item: item)
                    }
                } catch {
                    errorMessage = "加载选集超时（45 秒），请点右上角刷新重试。"
                    return
                }
                if episodes.isEmpty {
                    errorMessage = "该源没有返回可播放的集数（可能是需要登录或内容已下架）。"
                } else {
                    await prefetchFirstJSPlayURL(config: config)
                }
                return
            }
            let site = TVBoxSite(name: config.name, api: config.apiURL, searchable: true, ext: config.ext)
            do {
                episodes = try await withTimeout(seconds: 30) {
                    await TVBoxCMSClient.episodes(site: site, vodId: item.id, configId: configId)
                }
            } catch {
                errorMessage = "加载选集超时，请重试。"
                return
            }
            if episodes.isEmpty {
                errorMessage = "该源没有返回可直接播放的地址（可能是需要解析器的线路）。"
            }
            return
        }
        guard let plugin = pluginManager.enabledPlugins.first(where: { $0.id == item.pluginId }) else {
            errorMessage = "提供该内容的插件未启用。"
            return
        }
        do {
            episodes = try await withTimeout(seconds: 45) {
                try await pluginManager.episodes(id: item.id, on: plugin)
            }
            // Warm up the first episode's stream address while the user
            // is still reading, so tapping Play starts at once instead
            // of waiting on a plugin call.
            await prefetchFirstPlayURL(plugin: plugin)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Resolve the first episode's play URL in the background when the
    /// plugin only hands it out on `play` (i短剧 plugins do this).
    /// Capped: a stuck resolve must not hold `loadEpisodes` (and its
    /// loading indicator) forever.
    private func prefetchFirstPlayURL(plugin: InstalledPlugin) async {
        guard let first = episodes.first, first.playURL == nil else { return }
        guard let url = try? await withTimeout(seconds: 20, operation: {
            try await pluginManager.playURL(episodeId: first.id, on: plugin)
        }) else { return }
        if let slot = episodes.firstIndex(where: { $0.id == first.id }) {
            episodes[slot].playURL = url
        }
    }

    /// Same prefetch for TVBox JS sources: spider `detail` only hands
    /// out play *addresses*, and the first episode's direct URL is
    /// resolved here so tapping Play starts at once. A Bilibili
    /// episode resolves to `.unsupported` (DASH segments only) — its
    /// URL stays nil and the reason is shown when the user taps it.
    private func prefetchFirstJSPlayURL(config: TVBoxConfig) async {
        guard let first = episodes.first, first.playURL == nil else { return }
        guard case .direct(let url, let headers) = try? await withTimeout(seconds: 45, operation: {
            await TVBoxSpiderClient.shared.resolvePlay(config: config, episode: first)
        }) else { return }
        playHeadersByEpisode[first.id] = headers
        if let slot = episodes.firstIndex(where: { $0.id == first.id }) {
            episodes[slot].playURL = url
        }
    }
}
