// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

// MARK: - Settings
//
// Rows of glass panels rather than a system List, so the page keeps
// 映匣's canvas and hairlines: each group is a titled panel with a
// trailing control per row.

struct SettingsView: View {
    @EnvironmentObject private var mediaStore: MediaStore
    @EnvironmentObject private var cacheManager: CacheManager
    @EnvironmentObject private var pluginManager: PluginManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = PlaybackSettingsStore.shared

    @State private var showingClearCacheConfirm = false
    @State private var showingClearHistoryConfirm = false
    @State private var showingLicense = false
    @State private var showingSources = false

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    playbackGroup
                    danmakuGroup
                    qualityGroup
                    storageGroup
                    sourcesGroup
                    aboutGroup
                }
                .padding(.vertical, 18)
                .padding(.bottom, 20)
            }
            .background { ScreenBackdrop() }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("清除缓存？", isPresented: $showingClearCacheConfirm) {
                Button("清除", role: .destructive) { cacheManager.clearAll() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除已缓存的漫画页面和图片缓存。")
            }
            .alert("清除观看历史？", isPresented: $showingClearHistoryConfirm) {
                Button("清除", role: .destructive) { mediaStore.clearHistory() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除观看历史和播放进度，收藏不受影响。")
            }
            .sheet(isPresented: $showingLicense) { LicenseView() }
            .sheet(isPresented: $showingSources) { SourcesView() }
        }
    }

    // MARK: - Groups

    private var playbackGroup: some View {
        GlassSectionView(title: "播放") {
            GlassRowView(title: "倍速", subtitle: "记住上次选择") {
                Picker("倍速", selection: $settings.preferences.speed) {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                        Text("\(rate, specifier: "%g")x").tag(rate)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            divider
            GlassRowView(title: "画面比例") {
                Picker("画面比例", selection: $settings.preferences.aspectMode) {
                    ForEach(AspectMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            divider
            GlassRowView(title: "自动播放下一集") {
                Toggle("", isOn: $settings.preferences.autoPlayNext)
                    .labelsHidden()
            }
            divider
            GlassRowView(title: "睡眠定时", subtitle: "到点自动暂停播放") {
                Picker("睡眠定时", selection: $settings.preferences.sleepTimerMinutes) {
                    ForEach(SleepTimerOption.options, id: \.self) { minutes in
                        Text(minutes == 0 ? "关闭" : "\(minutes) 分钟").tag(minutes)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            divider
            note("画中画：播放器右下角的 PiP 按钮可在支持的设备上开启（需 iOS 14+，部分直播流不支持）。")
        }
    }

    private var danmakuGroup: some View {
        GlassSectionView(title: "弹幕") {
            GlassRowView(title: "显示弹幕") {
                Toggle("", isOn: $settings.preferences.danmaku.isEnabled)
                    .labelsHidden()
            }
            divider
            sliderRow("字号", value: Binding(
                get: { Double(settings.preferences.danmaku.fontSize) },
                set: { settings.preferences.danmaku.fontSize = CGFloat($0) }
            ), range: 12...28, step: 1, format: { "\(Int($0))" })
            divider
            sliderRow("不透明度", value: $settings.preferences.danmaku.opacity, range: 0.2...1.0, step: 0.05, format: { String(format: "%.2f", $0) })
            divider
            sliderRow("纵向位置", value: $settings.preferences.danmaku.verticalPosition, range: 0...1, step: 0.05, format: { String(format: "%.2f", $0) })
            divider
            VStack(alignment: .leading, spacing: 8) {
                DanmakuOverlayView(style: settings.preferences.danmaku)
                    .frame(height: 60)
                    .background(Color.black.opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            divider
            note("本应用没有弹幕源：以上仅为弹幕样式设置，播放时只显示样式预览，不会拉取或显示任何弹幕内容。")
        }
    }

    private var qualityGroup: some View {
        GlassSectionView(title: "画质") {
            GlassRowView(title: "画质增强", subtitle: "Core Image 锐化近似") {
                Picker("画质增强", selection: $settings.preferences.upscale) {
                    ForEach(UpscaleLevel.allCases, id: \.self) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            divider
            GlassRowView(title: "渲染压力大时自动降级") {
                Toggle("", isOn: $settings.preferences.autoDowngradeUpscale)
                    .labelsHidden()
            }
            divider
            note("最高 1080p：增强为 Core Image 锐化近似实现，并非真正的超分辨率；输出尺寸上限 1080p。")
            divider
            GlassRowView(title: "跳过明确标记的广告片段", subtitle: "仅 HLS 清单标记，默认关闭") {
                Toggle("", isOn: $settings.preferences.adSkipEnabled)
                    .labelsHidden()
            }
        }
    }

    private var storageGroup: some View {
        GlassSectionView(title: "存储") {
            GlassRowView(title: "漫画缓存", subtitle: "页面与图片缓存") {
                Text(ByteCountFormatter.string(fromByteCount: cacheManager.diskUsageBytes, countStyle: .file))
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            divider
            actionRow("清除缓存", tint: Palette.cyan) { showingClearCacheConfirm = true }
            divider
            actionRow("清除观看历史", tint: Palette.rose) { showingClearHistoryConfirm = true }
        }
    }

    private var sourcesGroup: some View {
        GlassSectionView(title: "源") {
            actionRow("源管理", subtitle: "插件源、TVBox 配置与测速", tint: Palette.indigo) { showingSources = true }
            divider
            GlassRowView(title: "插件引擎") {
                Text(pluginManager.engineName)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var aboutGroup: some View {
        GlassSectionView(title: "关于") {
            GlassRowView(title: "版本", subtitle: "MultiSourcePlayer") {
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            divider
            actionRow("开源许可证（GPL-3.0）", tint: Palette.amber) { showingLicense = true }
            divider
            note("MultiSourcePlayer 是一个通用的免费开源聚合播放器框架。本应用不自带任何视频，只内置一个提供占位漫画的示例插件。插件必须尊重版权和各网站的使用条款。")
        }
    }

    // MARK: - Row helpers

    private var divider: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 0.6)
            .padding(.leading, 16)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
    }

    private func actionRow(_ title: String, subtitle: String? = nil, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            GlassRowView(title: title, subtitle: subtitle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .buttonStyle(.plain)
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        format: @escaping (Double) -> String
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 68, alignment: .leading)
            Slider(value: value, in: range, step: step)
            Text(format(value.wrappedValue))
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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
                .font(.system(size: 13))
                .padding()
            }
            .background { ScreenBackdrop() }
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
