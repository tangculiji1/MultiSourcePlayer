// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Home tab (首页)
//
// Hero banner, continue-watching rail, featured rail, genre filter +
// sort, and a "plugin picks" row. The built-in public-domain library
// is the default content, so a fresh install is never empty; plugin
// content appears in the bottom row once a plugin is installed.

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
            ScrollView {
                VStack(spacing: 20) {
                    HeroBannerView(items: PublicDomainLibrary.featured) { item in
                        selected = item
                    }

                    if !mediaStore.continueWatching.isEmpty {
                        continueWatchingSection
                    }

                    featuredSection

                    VStack(spacing: 12) {
                        SectionHeaderView(title: "全部影片")
                        GenreChipRowView(genres: PublicDomainLibrary.genres, selected: $selectedGenre)
                        sortMenu
                        if filteredLibrary.isEmpty {
                            EmptyStateView(
                                icon: "film",
                                title: "这个类型下没有影片",
                                message: "换个类型试试。"
                            )
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                                ForEach(filteredLibrary) { item in
                                    Button { selected = item } label: {
                                        PosterCardView(
                                            item: item,
                                            width: 170,
                                            height: 230,
                                            progress: progressFraction(for: item)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    pluginPicksSection
                }
                .padding(.vertical)
            }
            .navigationTitle("首页")
            .task { await loadPluginPicks() }
            .navigationDestination(item: $selected) { item in
                VideoDetailView(item: item)
            }
        }
    }

    // MARK: - Sections

    private var continueWatchingSection: some View {
        VStack(spacing: 12) {
            SectionHeaderView(title: "继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(mediaStore.continueWatching) { item in
                        Button { selected = item } label: {
                            ContinueWatchingCardView(
                                item: item,
                                progress: mediaStore.progress(for: item.id)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var featuredSection: some View {
        VStack(spacing: 12) {
            SectionHeaderView(title: "精选推荐")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(PublicDomainLibrary.videos) { item in
                        Button { selected = item } label: {
                            PosterCardView(
                                item: item,
                                width: 140,
                                height: 200,
                                progress: progressFraction(for: item)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var sortMenu: some View {
        HStack {
            Text("排序")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Menu {
                ForEach(HomeSortOrder.allCases, id: \.self) { order in
                    Button(order.displayName) { sortOrder = order }
                }
            } label: {
                Label(sortOrder.displayName, systemImage: "arrow.up.arrow.down")
                    .font(.subheadline)
            }
            Spacer()
            Text("\(filteredLibrary.count) 部影片 · 全部为公有领域")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
    }

    private var pluginPicksSection: some View {
        VStack(spacing: 12) {
            SectionHeaderView(title: "来自插件")
            if listing.isLoading && listing.items.isEmpty {
                SkeletonPosterGridView(count: 4)
            } else if pluginPicks.isEmpty {
                InfoCardView(
                    icon: "puzzlepiece.extension",
                    title: "还没有安装插件",
                    message: "在「我的 → 插件管理」里添加插件后，这里会出现插件提供的影片。内置片库的影片不受影响。"
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(pluginPicks) { item in
                            Button { selected = item } label: {
                                PosterCardView(item: item, width: 140, height: 200)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    // MARK: - Helpers

    private func progressFraction(for item: MediaItem) -> Double? {
        mediaStore.progressFraction(for: item.id)
    }

    private func loadPluginPicks() async {
        listing.bind(to: pluginManager)
        await listing.load(kind: .video)
    }
}
