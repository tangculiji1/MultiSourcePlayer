// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVFAudio
import AVKit
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - Render surface
//
// YingXia draws the picture itself in an AVPlayerLayer and paints every
// control above it, instead of handing the screen to AVKit's `VideoPlayer`
// (whose chrome cannot be themed and whose gravity is not adjustable).
// This is the same approach: one layer, fill/fit by gravity, all chrome
// drawn by us.

final class PlayerLayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // `layerClass` guarantees this cast.
        guard let layer = layer as? AVPlayerLayer else { return AVPlayerLayer() }
        return layer
    }
}

struct PlayerSurface: UIViewRepresentable {
    var player: AVPlayer
    var fills: Bool

    func makeUIView(context: Context) -> PlayerLayerContainerView {
        let view = PlayerLayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerLayerContainerView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
        let gravity: AVLayerVideoGravity = fills ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity {
            view.playerLayer.videoGravity = gravity
        }
    }
}

// MARK: - System volume
//
// iOS has no public API to set the output volume, so this uses the same
// trick every third-party player does: a 1 pt MPVolumeView kept off screen
// and driven through its private UISlider.

struct SystemVolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
        view.showsRouteButton = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            VolumeControl.shared.attach(slider: VolumeControl.findSlider(in: view))
        }
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

final class VolumeControl {
    static let shared = VolumeControl()
    private weak var slider: UISlider?

    func attach(slider: UISlider?) {
        self.slider = slider
    }

    var value: Float { slider?.value ?? AVAudioSession.sharedInstance().outputVolume }

    func set(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        guard let slider else { return }
        slider.value = clamped
        slider.sendActions(for: .touchUpInside)
    }

    static func findSlider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        for subview in view.subviews {
            if let found = findSlider(in: subview) { return found }
        }
        return nil
    }
}

// MARK: - Panels

enum PlayerPanelKind: String, Identifiable, CaseIterable {
    case episodes
    case speed
    case info
    case tracks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .episodes: "选集"
        case .speed: "倍速"
        case .info: "播放信息"
        case .tracks: "音轨与字幕"
        }
    }

    var symbol: String {
        switch self {
        case .episodes: "list.bullet.rectangle"
        case .speed: "speedometer"
        case .info: "info.circle"
        case .tracks: "waveform"
        }
    }
}

// MARK: - Player

/// Custom player screen in YingXia's layout: full-bleed picture, a top bar
/// with the title and corner actions, a centre transport row, a scrubbable
/// seek bar with buffering, and a horizontally scrolling tool row whose
/// buttons open glass panels on the right. Controls auto-hide while playing,
/// stay up while paused, and come back on a tap.
struct VideoPlayerView: View {
    var url: URL
    var title: String
    var startAt: TimeInterval = 0
    var onProgress: ((TimeInterval) -> Void)? = nil
    var onEnded: (() -> Void)? = nil
    var onStalled: (() -> Void)? = nil
    var episodes: [Episode] = []
    var onSelectEpisode: ((Episode) -> Void)? = nil
    var switchSourceItem: MediaItem? = nil
    var onSwitchSource: ((InstalledPlugin, Episode) -> Void)? = nil
    var onPickSource: ((MediaItem) -> Void)? = nil

    @ObservedObject private var settings = PlaybackSettingsStore.shared
    @Environment(\.dismiss) private var dismissAction

    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var currentTime: TimeInterval = 0
    @State private var duration: TimeInterval = 0
    @State private var buffered: TimeInterval = 0
    @State private var progressTick = 0
    @State private var endedFired = false

    @State private var showChrome = true
    @State private var hideTask: Task<Void, Never>?
    @State private var statusTask: Task<Void, Never>?

    @State private var fillsScreen = false
    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0
    @State private var activePanel: PlayerPanelKind?
    @State private var showingTrackSheet = false
    @State private var showingSourcePicker = false
    @State private var playbackError: String?
    @State private var timeObserver: Any?

    // Gesture bookkeeping.
    @State private var hud: String?
    @State private var hudTask: Task<Void, Never>?
    @State private var brightnessBase: Double?
    @State private var volumeBase: Float?
    @State private var isBoosting = false

    private var speed: Double { settings.preferences.speed }

    private var nextEpisode: Episode? {
        let sorted = episodes.sorted { $0.index < $1.index }
        guard let current = sorted.firstIndex(where: { $0.playURL == url }) else { return nil }
        let next = current + 1
        return sorted.indices.contains(next) ? sorted[next] : nil
    }

    private var previousEpisode: Episode? {
        let sorted = episodes.sorted { $0.index < $1.index }
        guard let current = sorted.firstIndex(where: { $0.playURL == url }), current > 0 else { return nil }
        return sorted[current - 1]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                PlayerSurface(player: player, fills: fillsScreen || settings.preferences.aspectMode == .fill)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .gesture(pictureDrag)
                    .simultaneousGesture(boostGesture)
                    .simultaneousGesture(zoomGesture)
                    .highPriorityGesture(SpatialTapGesture(count: 2).onEnded { value in
                        let half = UIScreen.main.bounds.width / 2
                        if value.location.x < half { skip(by: -10) } else { skip(by: 10) }
                        poke()
                    })
                    .onTapGesture { toggleChrome() }
            } else {
                ProgressView().tint(.white)
            }

            chrome.opacity(showChrome ? 1 : 0)
                .allowsHitTesting(showChrome)
                .animation(.easeInOut(duration: 0.22), value: showChrome)

            panelOverlay
                .animation(.easeOut(duration: 0.18), value: activePanel)

            if let playbackError {
                errorCard(playbackError)
            }

            if let hud {
                Text(hud)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.45), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.6) }
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            SystemVolumeHost()
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
        }
        .statusBarHidden(!showChrome)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .onAppear {
            setUpPlayer()
            scheduleHide()
        }
        .onDisappear {
            player?.pause()
            hideTask?.cancel()
            statusTask?.cancel()
            hudTask?.cancel()
            if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
            timeObserver = nil
            if isBoosting { isBoosting = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
            if !endedFired { endedFired = true; handleEnded() }
        }
        .sheet(isPresented: $showingTrackSheet) {
            if let player { TrackSelectionSheet(player: player) }
        }
        .sheet(isPresented: $showingSourcePicker) {
            if let item = SourceSwitchSheetHost.item {
                SourceSwitchSheet(item: item) { picked in
                    showingSourcePicker = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        onPickSource?(picked)
                    }
                }
            }
        }
    }

    // MARK: Chrome

    private var chrome: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 170)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 210)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topRow
                Spacer(minLength: 0)
                transportRow
                bottomStack
            }
            .padding(.horizontal, 16)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var topRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    if let episode = episodes.first(where: { $0.playURL == url }), episodes.count > 1 {
                        Text(episode.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("\(format(currentTime)) / \(format(duration))")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
            }

            HStack(spacing: 10) {
                Button { dismissPlayer() } label: {
                    Image(systemName: "chevron.backward").frame(width: 40, height: 40)
                }
                .accessibilityLabel("返回")

                Button {
                    fillsScreen.toggle()
                    settings.preferences.aspectMode = fillsScreen ? .fill : .fit
                    poke()
                } label: {
                    Image(systemName: fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(fillsScreen ? "适应画面" : "填满画面")

                Button {
                    activePanel = activePanel == .info ? nil : .info
                    poke()
                } label: {
                    Image(systemName: "info.circle")
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("播放信息")

                Spacer(minLength: 0)

                if AVPictureInPictureController.isPictureInPictureSupported() {
                    Button { togglePictureInPicture() } label: {
                        Image(systemName: "pip.enter").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("画中画")
                }
            }
            .font(.system(size: 17, weight: .semibold))
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }

    private var transportRow: some View {
        HStack(spacing: 28) {
            if duration > 0 {
                Button { skip(by: -10); poke() } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 52, height: 52)
                }
                .accessibilityLabel("后退 10 秒")
            }

            Button { togglePlayback() } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 27, weight: .bold))
                    .frame(width: 68, height: 68)
                    .background(.white.opacity(0.16), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.8) }
            }
            .accessibilityLabel(isPlaying ? "暂停" : "播放")

            if duration > 0 {
                Button { skip(by: 10); poke() } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 52, height: 52)
                }
                .accessibilityLabel("前进 10 秒")
            }
        }
        .buttonStyle(.plain)
        .padding(.bottom, 18)
    }

    private var bottomStack: some View {
        VStack(spacing: 6) {
            if duration > 0 {
                SeekBar(
                    currentTime: currentTime,
                    duration: duration,
                    buffered: buffered,
                    isScrubbing: isScrubbing,
                    scrubValue: scrubValue,
                    onScrubBegan: { value in
                        isScrubbing = true
                        scrubValue = value
                        hideTask?.cancel()
                    },
                    onScrubChanged: { value in scrubValue = value },
                    onScrubEnded: { value in
                        isScrubbing = false
                        seek(to: value)
                        poke()
                    },
                    onTap: { value in
                        seek(to: value)
                        poke()
                    }
                )
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { step(to: previousEpisode) } label: {
                        Image(systemName: "backward.end.fill").frame(width: 40, height: 40)
                    }
                    .disabled(previousEpisode == nil)
                    .opacity(previousEpisode == nil ? 0.35 : 1)
                    .accessibilityLabel("上一集")

                    Button { togglePlayback() } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel(isPlaying ? "暂停" : "播放")

                    Button { step(to: nextEpisode) } label: {
                        Image(systemName: "forward.end.fill").frame(width: 40, height: 40)
                    }
                    .disabled(nextEpisode == nil)
                    .opacity(nextEpisode == nil ? 0.35 : 1)
                    .accessibilityLabel("下一集")

                    Button { activePanel = activePanel == .speed ? nil : .speed; poke() } label: {
                        Text("\(speedLabel)倍速")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 8)
                            .frame(height: 40)
                    }
                    .accessibilityLabel("倍速")

                    Spacer(minLength: 12)

                    panelButton(.episodes)
                    panelButton(.tracks)
                    if switchSourceItem != nil {
                        Button {
                            if let item = switchSourceItem {
                                SourceSwitchSheetHost.item = item
                                showingSourcePicker = true
                            }
                            poke()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.swap")
                                Text("换源")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 40)
                        }
                        .accessibilityLabel("换源")
                    }
                }
            }
            .frame(height: 40)
        }
        .padding(.bottom, 10)
    }

    private func panelButton(_ panel: PlayerPanelKind) -> some View {
        Button {
            if panel == .tracks {
                showingTrackSheet = true
            } else {
                activePanel = activePanel == panel ? nil : panel
            }
            poke()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: panel.symbol).font(.system(size: 16))
                Text(panel.title).font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(
                (activePanel == panel ? Color.white.opacity(0.2) : Color.white.opacity(0.08)),
                in: Capsule()
            )
            .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.6) }
        }
        .accessibilityLabel(panel.title)
    }

    // MARK: Panels

    private var panelOverlay: some View {
        Group {
            if let panel = activePanel {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { activePanel = nil; poke() }

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(panel.title).font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Button { activePanel = nil; poke() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                    ScrollView {
                        panelContent(panel).padding(.horizontal, 14).padding(.bottom, 16)
                    }
                }
                .frame(width: min(360, UIScreen.main.bounds.width - 40))
                .frame(maxHeight: 420)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
                }
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, 12)
                .padding(.top, 70)
                .padding(.bottom, 90)
            }
        }
    }

    @ViewBuilder
    private func panelContent(_ panel: PlayerPanelKind) -> some View {
        switch panel {
        case .episodes:
            episodeGrid
        case .speed:
            speedList
        case .info:
            infoList
        case .tracks:
            EmptyView()
        }
    }

    private var episodeGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 56), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(episodes.sorted { $0.index < $1.index }) { episode in
                let active = episode.playURL == url
                Button {
                    activePanel = nil
                    onSelectEpisode?(episode)
                } label: {
                    Text("\(episode.index + 1)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(
                            active ? Palette.accent : Color.white.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .foregroundStyle(active ? Palette.onAccent : .white)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var speedList: some View {
        VStack(spacing: 2) {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0], id: \.self) { rate in
                Button {
                    settings.preferences.speed = rate
                    if !isBoosting { player?.rate = Float(rate) }
                    activePanel = nil
                    poke()
                } label: {
                    HStack {
                        Text("\(rate, specifier: "%g")×")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                        Spacer()
                        if abs(speed - rate) < 0.001 {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Palette.accent)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var infoList: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoRow("地址", url.lastPathComponent.isEmpty ? "流媒体" : url.lastPathComponent)
            infoRow("进度", "\(format(currentTime)) / \(format(duration))")
            infoRow("画面", fillsScreen ? "填满（可能裁边）" : "适应")
            infoRow("倍速", "\(speedLabel)×")
            if let item = player?.currentItem {
                let size = item.presentationSize
                if size.width > 0 {
                    infoRow("分辨率", "\(Int(size.width))×\(Int(size.height))")
                }
                infoRow("缓冲", format(buffered))
            }
        }
        .padding(.vertical, 4)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
                .textSelection(.enabled)
        }
    }

    // MARK: Error

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 26))
                .foregroundStyle(.yellow)
            Text("播放失败")
                .font(.system(size: 16, weight: .semibold))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .lineLimit(4)
            HStack(spacing: 10) {
                Button("重试") { retry() }
                    .buttonStyle(PlayerActionButtonStyle(prominent: true))
                if switchSourceItem != nil {
                    Button("换个源") {
                        if let item = switchSourceItem {
                            SourceSwitchSheetHost.item = item
                            showingSourcePicker = true
                        }
                    }
                    .buttonStyle(PlayerActionButtonStyle(prominent: false))
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 300)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
        }
    }

    // MARK: Gestures

    private var pictureDrag: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) * 1.4 {
                    guard duration > 0 else { return }
                    let delta = Double(dx / max(UIScreen.main.bounds.width, 1)) * duration * 0.6
                    let target = min(max(0, (isScrubbing ? scrubValue : currentTime) + delta), duration)
                    isScrubbing = true
                    scrubValue = target
                    hud = "\(format(target))"
                    hideTask?.cancel()
                } else if abs(dy) > abs(dx) * 1.4 {
                    let startX = value.startLocation.x
                    if startX < UIScreen.main.bounds.width / 2 {
                        if brightnessBase == nil { brightnessBase = UIScreen.main.brightness }
                        let base = brightnessBase ?? UIScreen.main.brightness
                        let next = min(max(0, base - Double(dy) / 300), 0)
                        UIScreen.main.brightness = next
                        hud = "亮度 \(Int(next * 100))%"
                    } else {
                        if volumeBase == nil { volumeBase = VolumeControl.shared.value }
                        let base = volumeBase ?? 0.5
                        let next = min(max(0, base - Float(dy) / 300), 1)
                        VolumeControl.shared.set(next)
                        hud = "音量 \(Int(next * 100))%"
                    }
                    hideTask?.cancel()
                }
            }
            .onEnded { _ in
                if isScrubbing {
                    isScrubbing = false
                    seek(to: scrubValue)
                }
                brightnessBase = nil
                volumeBase = nil
                scheduleHUDDismiss()
                poke()
            }
    }

    private var boostGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.4, maximumDistance: 24)
            .onChanged { _ in
                guard duration > 0, !isBoosting else { return }
                isBoosting = true
                player?.rate = 2.0
                hud = "2× 长按加速"
                hideTask?.cancel()
            }
            .onEnded { _ in
                restoreRate()
                scheduleHUDDismiss()
            }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onEnded { value in
                if value.magnification > 1.05 {
                    fillsScreen = true
                } else if value.magnification < 0.95 {
                    fillsScreen = false
                }
                settings.preferences.aspectMode = fillsScreen ? .fill : .fit
                poke()
            }
    }

    private func restoreRate() {
        isBoosting = false
        player?.rate = Float(speed)
        hud = nil
    }

    // MARK: Setup

    private func setUpPlayer() {
        guard player == nil else { return }
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        self.player = player
        if startAt > 0 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600))
        }
        if let item = player.currentItem {
            watchStatus(item)
            if settings.preferences.upscale != .off {
                item.videoComposition = VideoUpscale.videoComposition(for: item.asset, level: settings.preferences.upscale)
            }
        }
        player.rate = Float(speed)
        isPlaying = true
        player.play()

        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            currentTime = time.seconds
            if let item = player.currentItem {
                let ranges = item.loadedTimeRanges.compactMap { $0.timeRangeValue }
                let end = ranges.map { $0.start.seconds + $0.duration.seconds }.max() ?? 0
                buffered = end.isFinite ? end : 0
            }
            progressTick += 1
            if progressTick % 10 == 0 { onProgress?(time.seconds) }
            if duration > 0 {
                if time.seconds >= duration - 0.4, !endedFired {
                    endedFired = true
                    handleEnded()
                } else if time.seconds < duration - 2 {
                    endedFired = false
                }
            }
        }

        Task {
            if let item = player.currentItem,
               let loaded = try? await item.asset.load(.duration) {
                let seconds = loaded.seconds
                if seconds.isFinite, seconds > 0 { duration = seconds }
            }
        }
    }

    private func watchStatus(_ item: AVPlayerItem) {
        statusTask?.cancel()
        statusTask = Task {
            for _ in 0..<40 {
                if Task.isCancelled { return }
                if item.status == .readyToPlay {
                    await MainActor.run { playbackError = nil }
                    return
                }
                if item.status == .failed {
                    let reason = item.error?.localizedDescription ?? "该地址无法播放，可能需要解析器或已失效。"
                    await MainActor.run { playbackError = reason }
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    // MARK: Transport

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying { player.pause() } else { player.play() }
        isPlaying.toggle()
        if isPlaying { scheduleHide() } else { hideTask?.cancel(); showChrome = true }
        poke()
    }

    private func skip(by seconds: Double) {
        guard let player, duration > 0 else { return }
        let target = min(max(0, currentTime + seconds), duration)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        currentTime = target
    }

    private func seek(to value: TimeInterval) {
        guard let player else { return }
        player.seek(to: CMTime(seconds: value, preferredTimescale: 600))
        currentTime = value
    }

    private func step(to episode: Episode?) {
        guard let episode else { return }
        onSelectEpisode?(episode)
    }

    private func retry() {
        playbackError = nil
        guard let player else { return }
        player.seek(to: .zero)
        player.play()
        isPlaying = true
        scheduleHide()
    }

    private func handleEnded() {
        if settings.preferences.autoPlayNext, let next = nextEpisode, onSelectEpisode != nil {
            onSelectEpisode?(next)
        } else {
            onEnded?()
        }
    }

    private func dismissPlayer() {
        onProgress?(currentTime)
        dismissAction()
    }

    // MARK: Chrome timing

    private func toggleChrome() {
        if showChrome {
            showChrome = false
            hideTask?.cancel()
        } else {
            showChrome = true
            poke()
        }
    }

    private func poke() {
        showChrome = true
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard isPlaying, activePanel == nil, !isScrubbing else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.22)) { showChrome = false }
                activePanel = nil
            }
        }
    }

    private func scheduleHUDDismiss() {
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { hud = nil }
        }
    }

    // MARK: PiP

    private func togglePictureInPicture() {
        // AVPlayerLayer-backed PiP needs a controller bound to the layer;
        // without one the system shows its own fallback button.
        guard let player else { return }
        let layer = AVPlayerLayer(player: player)
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.startPictureInPicture()
    }

    private var speedLabel: String {
        String(format: "%g", speed)
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(0, seconds) : 0)
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest)
                         : String(format: "%02d:%02d", minutes, rest)
    }

    private func format(_ seconds: Double) -> String { Self.format(seconds) }
}

// MARK: - Holders

/// The player builds its own `SourceSwitchSheet`, but the sheet needs a
/// media item; this keeps the wiring in one place instead of threading an
/// optional through every call site.
enum SourceSwitchSheetHost {
    static var item: MediaItem?
}

// MARK: - Tracks

/// Audio and subtitle selection for the item currently loaded, mirroring the
/// 音轨 / 字幕 buttons 映匣 puts in its tool row.
struct TrackSelectionSheet: View {
    let player: AVPlayer

    @Environment(\.dismiss) private var dismiss
    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var subtitleGroup: AVMediaSelectionGroup?
    @State private var selectedAudio: AVMediaSelectionOption?
    @State private var selectedSubtitle: AVMediaSelectionOption?

    var body: some View {
        NavigationStack {
            List {
                Section("音轨") {
                    if let group = audioGroup, !group.options.isEmpty {
                        ForEach(group.options, id: \.self) { option in
                            row(option, selected: selectedAudio == option) {
                                player.currentItem?.select(option, in: group)
                                selectedAudio = option
                            }
                        }
                    } else {
                        Text("该视频没有可切换的音轨").foregroundStyle(.secondary)
                    }
                }

                Section("字幕") {
                    if let group = subtitleGroup {
                        row(nil, selected: selectedSubtitle == nil, title: "关闭字幕") {
                            player.currentItem?.select(nil, in: group)
                            selectedSubtitle = nil
                        }
                        ForEach(group.options, id: \.self) { option in
                            row(option, selected: selectedSubtitle == option) {
                                player.currentItem?.select(option, in: group)
                                selectedSubtitle = option
                            }
                        }
                    } else {
                        Text("字幕由片源直接压制在画面里").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("音轨与字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ option: AVMediaSelectionOption?, selected: Bool, title: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title ?? option?.displayName ?? "默认")
                    .foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Palette.accent)
                }
            }
        }
    }

    private func load() {
        guard let item = player.currentItem else { return }
        audioGroup = item.asset.mediaSelectionGroup(forMediaCharacteristic: .audible)
        subtitleGroup = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible)
        selectedAudio = audioGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
        selectedSubtitle = subtitleGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
    }
}

// MARK: - Seek bar

private struct SeekBar: View {
    var currentTime: TimeInterval
    var duration: TimeInterval
    var buffered: TimeInterval
    var isScrubbing: Bool
    var scrubValue: TimeInterval
    var onScrubBegan: (TimeInterval) -> Void
    var onScrubChanged: (TimeInterval) -> Void
    var onScrubEnded: (TimeInterval) -> Void
    var onTap: (TimeInterval) -> Void

    private var shown: TimeInterval { isScrubbing ? scrubValue : currentTime }
    private var ratio: Double { duration > 0 ? min(max(shown / duration, 0), 1) : 0 }
    private var bufferedRatio: Double { duration > 0 ? min(max(buffered / duration, 0), 1) : 0 }
    var body: some View {
        HStack(spacing: 8) {
            Text(Self.format(shown))
                .frame(minWidth: 42, alignment: .leading)
            GeometryReader { proxy in
                let width = proxy.size.width
                let handle: CGFloat = isScrubbing ? 22 : 13
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                        .frame(height: isScrubbing ? 6 : 4)
                    Capsule().fill(.white.opacity(0.35))
                        .frame(width: max(0, width * bufferedRatio), height: isScrubbing ? 6 : 4)
                    Capsule().fill(.white)
                        .frame(width: max(0, width * ratio), height: isScrubbing ? 6 : 4)
                    Circle().fill(.white)
                        .frame(width: handle, height: handle)
                        .shadow(color: .black.opacity(0.35), radius: 3)
                        .offset(x: width * ratio - handle / 2)
                }
                .frame(width: width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            let location = min(max(0, value.location.x / max(width, 1)), 1)
                            let target = duration * location
                            if isScrubbing {
                                onScrubChanged(target)
                            } else {
                                onScrubBegan(target)
                            }
                        }
                        .onEnded { value in
                            guard duration > 0 else { return }
                            let location = min(max(0, value.location.x / max(width, 1)), 1)
                            onScrubEnded(duration * location)
                        }
                )
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            guard duration > 0 else { return }
                            onTap(duration * min(max(0, value.location.x / max(width, 1)), 1))
                        }
                )
            }
            .frame(height: 34)
            Text(Self.format(duration))
                .frame(minWidth: 42, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.8))
        .animation(.easeOut(duration: 0.15), value: isScrubbing)
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(0, seconds) : 0)
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest)
                         : String(format: "%02d:%02d", minutes, rest)
    }
}

// MARK: - Button styles

struct PlayerActionButtonStyle: ButtonStyle {
    var prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(prominent ? Palette.onAccent : .white)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(
                prominent ? Palette.accent : Color.white.opacity(0.14),
                in: Capsule()
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
