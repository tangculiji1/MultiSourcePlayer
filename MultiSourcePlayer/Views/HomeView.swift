// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Home tab (首页)
//
// Laid out after 映匣's Discover page:
//   1. a full-bleed editorial hero that runs under the status bar,
//   2. a continue-watching rail of 16:9 cards,
//   3. plugin content as a poster rail.
//
// The app bundles NO video any more (the demo videos were removed on
// 2026-12-02), so a fresh install shows a guided empty state until
// the user adds a plugin or a video source. The hero features the
// first plugin picks once any exist.

enum HomeSortOrder: String, CaseIterable {
    case newest = "最新"
    case title = "标题"

    var displayName: String { rawValue }
}

struct HomeView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var selected: MediaItem?
    @State private var showingSearch = false
    @State private var showingPlugins = false
    @State private var showingSources = false

    private var pluginPicks: [MediaItem] {
        // The bundled sample plugin only returns a placeholder manga
        // now, so it never contributes video picks.
        listing.items.filter { $0.pluginId != "sample-public-domain" }
    }

    private var hasAnyContent: Bool {
        !mediaStore.continueWatching.isEmpty || !pluginPicks.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DSLayout.sectionSpacing) {
                    if !pluginPicks.isEmpty {
                        HeroBannerView(items: Array(pluginPicks.prefix(3)), onSelect: { selected = $0 })
                            .padding(.bottom, 4)
                    }

                    if !mediaStore.continueWatching.isEmpty {
                        continueWatchingSection
                    }

                    pluginRail

                    if !hasAnyContent {
                        guidedEmptyState
                    }

                    InfoCardView(
                        icon: "shield.lefthalf.filled",
                        title: "不带任何内置视频",
                        message: "本应用不自带视频内容。真实内容源需要你自己安装插件或添加视频源，插件必须遵守版权和各网站的使用条款。"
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
            .sheet(isPresented: $showingPlugins) { PluginManagerView() }
            .sheet(isPresented: $showingSources) { SourcesView() }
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

    private var pluginRail: some View {
        VStack(alignment: .leading, spacing: DSLayout.headerSpacing) {
            SectionHeaderView(title: "来自插件")
            if listing.isLoading && listing.items.isEmpty {
                SkeletonPosterGridView(count: 3)
            } else if pluginPicks.isEmpty {
                InfoCardView(
                    icon: "puzzlepiece.extension",
                    title: "还没有安装插件",
                    message: "在「我的 → 插件管理」里添加插件后，这里会出现插件提供的影片。"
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

    /// First-run guide: the app ships with no video, so point the user
    /// at the two ways to get some instead of leaving a blank page.
    private var guidedEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("还没有内容")
                .font(.system(size: 18, weight: .semibold))
            Text("这里不带任何演示视频。装一个插件，或者加一个视频源，影片就会出现在这里。")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("添加插件") { showingPlugins = true }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Palette.accent, in: Capsule())
                Button("添加视频源") { showingSources = true }
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.6))
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassPanel()
        .padding(.horizontal, DSLayout.gutter)
    }

    // MARK: - Helpers

    private func loadPluginPicks() async {
        listing.bind(to: pluginManager)
        await listing.load(kind: .video)
    }
}
