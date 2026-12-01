// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var cacheManager: CacheManager
    @EnvironmentObject private var pluginManager: PluginManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = PlaybackSettingsStore.shared

    @State private var showingClearCacheConfirm = false
    @State private var showingClearHistoryConfirm = false
    @State private var showingLicense = false

    var body: some View {
        NavigationStack {
            List {
                Section("存储") {
                    HStack {
                        Text("漫画缓存")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: cacheManager.diskUsageBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Button("清除缓存") { showingClearCacheConfirm = true }
                    Button("清除观看历史", role: .destructive) { showingClearHistoryConfirm = true }
                }

                Section("播放设置") {
                    Picker("倍速", selection: $settings.preferences.speed) {
                        ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                            Text("\(rate, specifier: "%g")x").tag(rate)
                        }
                    }
                    Picker("画面比例", selection: $settings.preferences.aspectMode) {
                        ForEach(AspectMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    Toggle("自动播放下一集", isOn: $settings.preferences.autoPlayNext)
                    Picker("睡眠定时", selection: $settings.preferences.sleepTimerMinutes) {
                        ForEach(SleepTimerOption.options, id: \.self) { minutes in
                            Text(minutes == 0 ? "关闭" : "\(minutes) 分钟").tag(minutes)
                        }
                    }
                    Text("画中画：播放器右下角的 PiP 按钮可在支持的设备上开启（需 iOS 14+，部分直播流不支持）。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("弹幕") {
                    Toggle("显示弹幕", isOn: $settings.preferences.danmaku.isEnabled)
                    HStack {
                        Text("字号")
                        Slider(value: $settings.preferences.danmaku.fontSize, in: 12...28, step: 1)
                        Text("\(Int(settings.preferences.danmaku.fontSize))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("不透明度")
                        Slider(value: $settings.preferences.danmaku.opacity, in: 0.2...1.0, step: 0.05)
                        Text("\(settings.preferences.danmaku.opacity, specifier: "%.2f")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("纵向位置")
                        Slider(value: $settings.preferences.danmaku.verticalPosition, in: 0...1, step: 0.05)
                        Text("\(settings.preferences.danmaku.verticalPosition, specifier: "%.2f")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    DanmakuOverlayView(style: settings.preferences.danmaku)
                        .frame(height: 60)
                        .background(Color.black.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("本应用没有弹幕源：以上仅为弹幕样式设置，播放时只显示样式预览，不会拉取或显示任何弹幕内容。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("画质") {
                    Picker("画质增强", selection: $settings.preferences.upscale) {
                        ForEach(UpscaleLevel.allCases, id: \.self) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    Toggle("渲染压力大时自动降级", isOn: $settings.preferences.autoDowngradeUpscale)
                    Text("最高 1080p：增强为 Core Image 锐化近似实现，并非真正的超分辨率；输出尺寸上限 1080p。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("广告跳过") {
                    Toggle("跳过明确标记的广告片段", isOn: $settings.preferences.adSkipEnabled)
                    Text("仅跳过 HLS 清单中明确标记为广告的片段，无启发式检测，默认关闭。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("源") {
                    NavigationLink("源管理") { SourcesView() }
                }

                Section("播放器") {
                    Text("视频使用系统 AVPlayer 播放；短剧上下滑动切换；漫画竖向滚动阅读，阅读进度会自动保存。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("0.1.0").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("插件引擎")
                        Spacer()
                        Text(pluginManager.engineName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text("MultiSourcePlayer 是一个通用的免费开源聚合播放器框架。本应用不自带任何真实内容源，只内置一个公有领域示例插件。插件必须尊重版权和各网站的使用条款。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("开源许可证（GPL-3.0）") { showingLicense = true }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("清除缓存？", isPresented: $showingClearCacheConfirm) {
                Button("清除", role: .destructive) {
                    cacheManager.clearAll()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除已缓存的漫画页面和图片缓存。")
            }
            .alert("清除观看历史？", isPresented: $showingClearHistoryConfirm) {
                Button("清除", role: .destructive) {
                    mediaStore.clearHistory()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除观看历史和播放进度，收藏不受影响。")
            }
            .sheet(isPresented: $showingLicense) {
                LicenseView()
            }
        }
    }
}

/// Short license summary with the full text available in the repo's
/// LICENSE file (the sheet shows the summary; the file is authoritative).
struct LicenseView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text("""
                    MultiSourcePlayer
                    Copyright (C) 2026 MultiSourcePlayer contributors

                    This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

                    This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

                    You should have received a copy of the GNU General Public License along with this program. If not, see <https://www.gnu.org/licenses/>.

                    完整许可证文本见仓库根目录的 LICENSE 文件。
                    """)
                .padding()
            }
            .navigationTitle("GPL-3.0")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
