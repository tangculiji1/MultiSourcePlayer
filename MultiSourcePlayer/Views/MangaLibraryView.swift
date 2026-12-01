// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Manga library (grid)

struct MangaLibraryView: View {
    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @StateObject private var listing = ListingService()

    @State private var selected: MediaItem?
    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ScrollView {
                if listing.isLoading && listing.items.isEmpty {
                    ProgressView().padding()
                } else if listing.items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "book.pages")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("还没有漫画")
                            .font(.headline)
                        Text("安装一个提供漫画的插件后，这里会出现内容。\n自带的示例插件只有占位漫画，没有真实漫画内容。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    VStack(spacing: 16) {
                        InfoCardView(
                            icon: "info.circle",
                            title: "关于演示漫画",
                            message: "示例插件的占位漫画只有 3 页本地演示图（DemoManga），用来试读器。真实漫画请通过插件添加；本应用不捆绑任何漫画源。"
                        )
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(listing.items) { item in
                                Button { selected = item } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        CoverImage(url: item.coverURL, width: 110, height: 150)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            .shadow(color: .black.opacity(0.15), radius: 5, x: 0, y: 3)
                                        Text(item.title)
                                            .font(.subheadline)
                                            .lineLimit(2)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("漫画")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task { await load() }
            .navigationDestination(item: $selected) { item in
                MangaDetailView(item: item)
            }
        }
    }

    private func load() async {
        listing.bind(to: pluginManager)
        await listing.load(kind: .manga)
    }
}

// MARK: - Manga detail (chapter list)

struct MangaDetailView: View {
    var item: MediaItem

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @State private var chapters: [Chapter] = []
    @State private var reading: Chapter?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    CoverImage(url: item.coverURL, width: 72, height: 100)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.headline)
                        if let author = item.author {
                            Text(author).foregroundStyle(.secondary)
                        }
                        if let description = item.description {
                            Text(description).font(.subheadline).lineLimit(4)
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
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }

            Section("章节") {
                ForEach(chapters) { chapter in
                    Button {
                        reading = chapter
                        mediaStore.recordView(item)
                    } label: {
                        HStack {
                            Text("第 \(chapter.index + 1) 话")
                            Text(chapter.title).foregroundStyle(.secondary)
                            Spacer()
                            if let count = chapter.pageCount {
                                Text("\(count) 页").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadChapters() }
        .sheet(item: $reading) { chapter in
            MangaReaderView(item: item, chapter: chapter)
        }
    }

    private func loadChapters() async {
        guard let plugin = pluginManager.enabledPlugins.first(where: { $0.id == item.pluginId }) else {
            errorMessage = "提供该内容的插件未启用。"
            return
        }
        do {
            chapters = try await pluginManager.chapters(id: item.id, on: plugin)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Manga reader (vertical scroll)

/// Vertical-scroll reader. Pages are downloaded through `CacheManager`,
/// so a page is fetched once and then read from disk; the next three
/// pages are prefetched while reading. Reading progress (page index)
/// is saved to `MediaStore` so the reader can resume.
struct MangaReaderView: View {
    var item: MediaItem
    var chapter: Chapter

    @EnvironmentObject private var pluginManager: PluginManager
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var cacheManager: CacheManager
    @Environment(\.dismiss) private var dismiss

    @State private var pages: [MangaPage] = []
    @State private var currentPage = 0
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                if isLoading {
                    ProgressView("正在加载章节…")
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        Text(errorMessage).foregroundStyle(.red)
                        Button("重试") { Task { await loadPages() } }
                    }
                    .padding()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                                    MangaPageView(page: page)
                                        .id(index)
                                        .onAppear {
                                            currentPage = index
                                            cacheManager.prefetch(pages: pages, from: index)
                                            saveProgress()
                                        }
                                }
                            }
                        }
                        .onChange(of: currentPage) { _, _ in }
                        .onAppear {
                            // Resume where the user left off.
                            let start = mediaStore.progress(for: item.id)?.pageIndex ?? 0
                            if start > 0, start < pages.count {
                                proxy.scrollTo(start, anchor: .top)
                            }
                        }
                    }
                }
            }
            .navigationTitle(chapter.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await loadPages() }
        }
    }

    private func loadPages() async {
        isLoading = true
        defer { isLoading = false }
        guard let plugin = pluginManager.enabledPlugins.first(where: { $0.id == item.pluginId }) else {
            errorMessage = "提供该内容的插件未启用。"
            return
        }
        do {
            pages = try await pluginManager.pages(chapterId: chapter.id, on: plugin)
            currentPage = mediaStore.progress(for: item.id)?.pageIndex ?? 0
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveProgress() {
        mediaStore.saveProgress(PlaybackProgress(
            mediaId: item.id,
            chapterId: chapter.id,
            pageIndex: currentPage,
            updatedAt: Date()
        ))
    }
}

/// One manga page: cached file if available, otherwise download on appear.
struct MangaPageView: View {
    var page: MangaPage

    @EnvironmentObject private var cacheManager: CacheManager
    @State private var localURL: URL?
    @State private var failed = false

    var body: some View {
        Group {
            if let localURL {
                AsyncImage(url: localURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                    default:
                        pagePlaceholder
                    }
                }
            } else if failed {
                pagePlaceholder
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 400)
            }
        }
        .task {
            if let cached = cacheManager.cachedFileURL(for: page.imageURL) {
                localURL = cached
            } else if let file = try? await cacheManager.cachedPage(imageURL: page.imageURL) {
                localURL = file
            } else {
                failed = true
            }
        }
    }

    private var pagePlaceholder: some View {
        ZStack {
            Color.gray.opacity(0.2)
            VStack(spacing: 8) {
                Image(systemName: "photo")
                Text("第 \(page.index + 1) 页加载失败")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }
}
