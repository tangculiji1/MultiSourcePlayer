// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live TV (the 直播 tab)
//
// Channels come only from the user's own M3U import. The app ships
// no channel list and no EPG data.

struct LiveView: View {
    @StateObject private var store = LiveStore()

    @State private var selectedGroup: String? = nil
    @State private var showingImporter = false
    @State private var importError: String?
    @State private var playing: LiveChannel?

    private var visibleChannels: [LiveChannel] {
        store.channels(inGroup: selectedGroup)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !store.groups.isEmpty {
                    groupPicker
                }
                List {
                    if !store.favoriteChannels.isEmpty, selectedGroup == nil {
                        Section("收藏") {
                            ForEach(store.favoriteChannels) { channel in
                                channelRow(channel)
                            }
                        }
                    }
                    Section(selectedGroup ?? "全部频道") {
                        if visibleChannels.isEmpty {
                            Text("还没有频道\n导入自己的 M3U 播放列表后，这里会出现直播频道。")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(visibleChannels) { channel in
                                channelRow(channel)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background { ScreenBackdrop() }
            .navigationTitle("直播")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入 M3U") { showingImporter = true }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [UTType(filenameExtension: "m3u") ?? .plainText],
                allowsMultipleSelection: false
            ) { result in
                importResult(result)
            }
            .alert("导入失败", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好") { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .sheet(item: $playing) { channel in
                NavigationStack {
                    VideoPlayerView(url: channel.streamURL, title: channel.title)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") { playing = nil }
                            }
                        }
                }
            }
        }
    }

    private var groupPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                groupChip(id: nil, name: "全部")
                ForEach(store.groups, id: \.self) { group in
                    groupChip(id: group, name: group)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func groupChip(id: String?, name: String) -> some View {
        Button {
            selectedGroup = id
        } label: {
            Text(name)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selectedGroup == id ? Color.accentColor : Color.gray.opacity(0.2))
                .foregroundStyle(selectedGroup == id ? .white : .primary)
                .clipShape(Capsule())
        }
    }

    private func channelRow(_ channel: LiveChannel) -> some View {
        let programs = EPGStore.programs(for: channel)
        let now = programs.first(where: \.isNow)
        return Button {
            playing = channel
        } label: {
            HStack(spacing: 12) {
                CoverImage(url: channel.logoURL, width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.title)
                        .font(.headline)
                        .lineLimit(1)
                    if let now {
                        Text("正在播：\(now.title)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let group = channel.group {
                        Text(group)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("暂无节目单")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    store.toggleFavorite(channel)
                } label: {
                    Image(systemName: store.isFavorite(channel) ? "star.fill" : "star")
                        .foregroundStyle(store.isFavorite(channel) ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .swipeActions {
            Button(role: .destructive) { store.removeChannel(channel) } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func importResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            guard url.startAccessingSecurityScopedResource() else {
                importError = "无法访问该文件。"
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                importError = "未能读取 M3U 文件（需要 UTF-8 编码）。"
                return
            }
            store.importM3U(text: text)
            if store.channels.isEmpty {
                importError = "未从该文件中解析到任何频道。"
            }
        }
    }
}

// MARK: - Live detail (required by SearchView)

/// Detail for a search result of kind `.live`: finds the matching
/// imported channel by id/title and plays its stream, with now/next
/// EPG rows when programme data is available.
struct LiveDetailView: View {
    var item: MediaItem

    @StateObject private var store = LiveStore()

    private var channel: LiveChannel? {
        store.channels.first {
            $0.id == item.id || $0.title == item.title || $0.tvgId == item.id
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let channel {
                    Text(channel.title).font(.title2).bold()
                    if let group = channel.group {
                        Text(group).foregroundStyle(.secondary)
                    }
                    VideoPlayerView(url: channel.streamURL, title: channel.title)
                        .frame(height: 220)
                    epgSection(channel)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "tv.slash")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(item.title).font(.headline)
                        Text("未找到对应直播频道，请先导入 M3U")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Text("在「直播」标签页点「导入 M3U」，导入包含该频道的播放列表后即可观看。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                }
            }
            .padding()
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func epgSection(_ channel: LiveChannel) -> some View {
        let programs = EPGStore.programs(for: channel).sorted { $0.start < $1.start }
        let now = programs.first(where: \.isNow)
        let next = programs.first(where: { $0.start > Date() })
        return VStack(alignment: .leading, spacing: 8) {
            Text("节目单").font(.headline)
            if let now {
                epgRow(label: "正在播", program: now)
            }
            if let next {
                epgRow(label: "接下来", program: next)
            }
            if now == nil, next == nil {
                Text("暂无节目单（EPG 需随用户自己的 XMLTV/M3U 数据导入，本应用不内置节目单）。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func epgRow(label: String, program: EPGProgram) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text(program.title).font(.subheadline)
                Text("\(program.start, style: .time) – \(program.end, style: .time)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}
