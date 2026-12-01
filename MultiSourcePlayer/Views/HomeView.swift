// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Home tab (首页)
//
// Laid out after 映匣's Discover page:
//   1. a full-bleed editorial hero that runs under the status bar,
//   2. a continue-watching rail of 16:9 cards,
//   3. a wide "精选" rail of key art,
//   4. the full library as an adaptive poster wall with chips + sort,
//   5. plugin content and a closing note.
//
// The built-in public-domain library is the default content, so a fresh
// install is never empty; plugin content appears once a plugin is installed.

enum HomeSortOrder: String, CaseIterable {
    case newest = "最新"
    case title = "标题"
    case longest = "片长"

    var displayName: String { rawValue }
}

struct HomeView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var selected: MediaItem?
    @State private var selectedGenre = "全部"
    @State private var sortOrder: HomeSortOrder = .newest
    @State private var showingSearch = false

    private var filteredLibrary: [MediaItem] {
        var items = PublicDomainLibrary.videos
        if selectedGenre != "全部" {
            items = items.filter { $0.tags.contains(selectedGenre) }
        }
        switch sortOrder {
        case .newest:
            items.sort { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        case .title:
            items.sort { $0.title < $1.title }
        case .longest:
            items.sort {
                (PublicDomainLibrary.duration(for: $0.id) ?? 0)
                    > (PublicDomainLibrary.duration(for: $1.id) ?? 0)
            }
        }
        return items
    }

    private var pluginPicks: [MediaItem] {
        // Exclude the sample plugin's demo videos: the built-in
        // library already shows them with archive.org streams.
        listing.items.filter { $0.pluginId != "sample-public-domain" }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DSLayout.sectionSpacing) {
                    HeroBannerView(items: PublicDomainLibrary.featured, onSelect: { selected = $0 })
                        .padding(.bottom, 4)

                    if !mediaStore.continueWatching.isEmpty {
                        continueWatchingSection
                    }

                    featuredRail

                    libraryWall

                    pluginRail

                    InfoCardView(
                        icon: "shield.lefthalf.filled",
                        title: "只带公有领域内容",
                        message: "内置片库的链接都指向 Internet Archive 与 Project Gutenberg。真实内容源需要你自己安装插件，插件必须遵守版权和各网站的使用条款。"
                    )
                    .padding(.bottom, 24)
                }
            }
            .ignoresSafeArea(edges: .top)
            .background { ScreenBackdrop() }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topTrailing) {
                Button { showingSearch = true } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.6))
                }
                .buttonStyle(LiftButtonStyle(scale: 0.92))
                .padding(.top, 62)
                .padding(.trailing, DSLayout.gutter)
            }
            .task { await loadPluginPicks() }
            .refreshable { await loadPluginPicks() }
            .sheet(isPresented: $showingSearch) { SearchView() }
            .navigationDestination(item: $selected) { item in
                VideoDetailView(item: item)
            }
        }
    }

    // MARK: - Rails

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            SectionHeaderView(title: "继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSLayout.cardSpacing) {
                    ForEach(mediaStore.continueWatching) { item in
                        Button { selected = item } label: {
                            ContinueWatchingCardView(
                                item: item,
                                progress: mediaStore.progress(for: item.id)
                            )
                        }
                        .buttonStyle(LiftButtonStyle())
                    }
                }
                .padding(.horizontal, DSLayout.gutter)
            }
        }
    }

    private var featuredRail: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            SectionHeaderView(title: "精选推荐", actionTitle: "全部") {
                selected = PublicDomainLibrary.videos.first
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSLayout.cardSpacing) {
                    ForEach(PublicDomainLibrary.videos) { item in
                        Button { selected = item } label: {
                            LandscapeTileView(item: item, caption: caption(for: item))
                        }
                        .buttonStyle(LiftButtonStyle())
                    }
                }
                .padding(.horizontal, DSLayout.gutter)
            }
        }
    }

    // MARK: - Library wall

    private var libraryWall: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            HStack(alignment: .center) {
                Text("全部影片")
                    .font(.system(size: 21, weight: .semibold))
                Spacer()
                sortMenu
            }
            .padding(.horizontal, DSLayout.gutter)

            GenreChipRowView(genres: PublicDomainLibrary.genres, selected: $selectedGenre)

            if filteredLibrary.isEmpty {
                EmptyStateView(
                    icon: "film",
                    title: "这个类型下没有影片",
                    message: "换个类型试试。"
                )
            } else {
                LazyVGrid(columns: DSLayout.posterColumns, spacing: DSLayout.gridRowSpacing) {
                    ForEach(filteredLibrary) { item in
                        Button { selected = item } label: {
                            PosterCardView(
                                item: item,
                                width: posterWidth,
                                height: posterWidth * 1.42,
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

    private var sortMenu: some View {
        Menu {
            ForEach(HomeSortOrder.allCases, id: \.self) { order in
                Button {
                    sortOrder = order
                } label: {
                    if order == sortOrder {
                        Label(order.displayName, systemImage: "checkmark")
                    } else {
                        Text(order.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11, weight: .semibold))
                Text(sortOrder.displayName)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.6))
            }
        }
    }

    private var pluginRail: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            SectionHeaderView(title: "来自插件")
            if listing.isLoading && listing.items.isEmpty {
                SkeletonPosterGridView(count: 3)
            } else if pluginPicks.isEmpty {
                InfoCardView(
                    icon: "puzzlepiece.extension",
                    title: "还没有安装插件",
                    message: "在「我的 → 插件管理」里添加插件后，这里会出现插件提供的影片。内置片库的影片不受影响。"
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSLayout.cardSpacing) {
                        ForEach(pluginPicks) { item in
                            Button { selected = item } label: {
                                PosterCardView(item: item, width: 118, height: 168)
                            }
                            .buttonStyle(LiftButtonStyle())
                        }
                    }
                    .padding(.horizontal, DSLayout.gutter)
                }
            }
        }
    }

    // MARK: - Helpers

    /// Poster width for the adaptive wall: three columns on a phone.
    private var posterWidth: CGFloat {
        let screen = UIScreen.main.bounds.width
        let usable = screen - DSLayout.gutter * 2 - DSLayout.gridSpacing * 2
        return max(96, usable / 3)
    }

    private func caption(for item: MediaItem) -> String {
        if let duration = PublicDomainLibrary.duration(for: item.id) {
            return "\(Int(duration / 60)) 分钟 · \(item.kind.displayName)"
        }
        return item.kind.displayName
    }

    private func loadPluginPicks() async {
        listing.bind(to: pluginManager)
        await listing.load(kind: .video)
    }
}
