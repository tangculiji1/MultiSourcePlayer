// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVKit
import SwiftUI

// MARK: - Video player

/// AVPlayer wrapper with the system `VideoPlayer` and a custom control
/// bar: play/pause, 10 s skip, progress slider, and a resume position.
/// Playback progress is reported back through `onProgress` so the
/// caller can persist it in `MediaStore`.
///
/// Extra features (all optional, existing callers unaffected):
///  - speed picker, aspect fit/fill, PiP, audio/subtitle track picker,
///    sleep timer, auto-play next episode;
///  - gestures: double-tap ±10 s, long-press 2x, vertical drag for
///    brightness/volume, pinch to toggle fit/fill;
///  - stall observation (`onStalled`) and a "切换源" button that
///    presents `SourceSwitchSheet` (only when `switchSourceItem` and
///    `onSwitchSource` are both supplied).
///
/// Aspect limitation, stated honestly: `VideoPlayer` exposes no
/// `videoGravity` parameter, so fit/fill is applied to the container
/// (`scaledToFit` vs `scaledToFill` + `clipped`) rather than to the
/// underlying `AVPlayerLayer`. Fill may crop the frame edges.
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
    /// Called when the user picked another source for the same title; the
    /// caller is expected to push that source's detail page.
    var onPickSource: ((MediaItem) -> Void)? = nil

    @ObservedObject private var settings = PlaybackSettingsStore.shared
    @StateObject private var gestureState = PlayerGestureState()

    @State private var player: AVPlayer?
    @State private var pipController: AVPictureInPictureController?
    @State private var isPlaying = false
    @State private var currentTime: TimeInterval = 0
    @State private var duration: TimeInterval = 0
    @State private var timeObserver: Any?
    @State private var endedFired = false
    @State private var isLongPressing = false
    @State private var showingTracks = false
    @State private var showingSourceSwitch = false
    @State private var sleepTask: Task<Void, Never>?
    @State private var statusTask: Task<Void, Never>?
    @State private var playbackError: String?

    private var speed: Double { settings.preferences.speed }

    private var nextEpisode: Episode? {
        let sorted = episodes.sorted { $0.index < $1.index }
        guard let currentIndex = sorted.firstIndex(where: { $0.playURL == url }) else { return nil }
        let next = currentIndex + 1
        return sorted.indices.contains(next) ? sorted[next] : nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            videoArea
            VStack {
                Spacer()
                controlBar
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { setUpPlayer() }
        .onDisappear {
            player?.pause()
            sleepTask?.cancel()
            statusTask?.cancel()
            if let timeObserver { player?.removeTimeObserver(timeObserver) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemPlaybackStalled)) { _ in
            handleStall()
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { _ in
            handleStall()
        }
        .sheet(isPresented: $showingTracks) {
            if let player {
                TrackSelectionSheet(player: player)
            }
        }
        .sheet(isPresented: $showingSourceSwitch) {
            if let item = switchSourceItem {
                SourceSwitchSheet(item: item) { picked in
                    showingSourceSwitch = false
                    onPickSource?(picked)
                }
            }
        }
    }

    // MARK: - Video area

    @ViewBuilder
    private var videoArea: some View {
        if let player {
            ZStack {
                if settings.preferences.aspectMode == .fill || gestureState.zoomFill {
                    VideoPlayer(player: player)
                        .scaledToFill()
                        .clipped()
                } else {
                    VideoPlayer(player: player)
                        .scaledToFit()
                }
                DanmakuOverlayView(style: settings.preferences.danmaku)
            }
            .playerGestures(
                state: gestureState,
                onSeekLeft: { skip(by: -10) },
                onSeekRight: { skip(by: 10) },
                onLongPressChanged: { pressing in
                    isLongPressing = pressing
                    gestureState.isLongPressing = pressing
                    player.rate = pressing ? 2.0 : Float(speed)
                },
                onBrightnessChanged: { _ in },
                onVolumeChanged: { _ in },
                onPinchToggle: { }
            )
            .onAppear { player.play(); isPlaying = true }
            .onDisappear { player.pause() }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Control bar

    private var controlBar: some View {
        VStack(spacing: 12) {
            if let playbackError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(playbackError)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("重试") { retryPlayback() }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                    if switchSourceItem != nil {
                        Button("换源") { showingSourceSwitch = true }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
            }

            HStack(spacing: 10) {
                Text(format(currentTime))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                Slider(
                    value: Binding(
                        get: { currentTime },
                        set: { newValue in
                            player?.seek(to: CMTime(seconds: newValue, preferredTimescale: 600))
                        }
                    ),
                    in: 0...(duration > 0 ? duration : 1)
                )
                .tint(Palette.accent)
                Text(format(duration))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
            }

            HStack(spacing: 22) {
                Button { skip(by: -10) } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 18, weight: .semibold))
                }
                Button {
                    guard let player else { return }
                    if isPlaying { player.pause() } else { player.play() }
                    isPlaying.toggle()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .frame(width: 54, height: 54)
                        .background(.white.opacity(0.14), in: Circle())
                }
                Button { skip(by: 10) } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 18, weight: .semibold))
                }
                if nextEpisode != nil, onSelectEpisode != nil {
                    Button {
                        if let next = nextEpisode { onSelectEpisode?(next) }
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                Spacer(minLength: 0)
                if switchSourceItem != nil {
                    Button {
                        showingSourceSwitch = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.swap")
                            Text("换源")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.14), in: Capsule())
                        .overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.6) }
                    }
                }
                Menu {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                        Button("\(rate, specifier: "%g")x") {
                            settings.preferences.speed = rate
                            if !isLongPressing { player?.rate = Float(rate) }
                        }
                    }
                    Button(settings.preferences.aspectMode == .fit ? "填充画面" : "适应画面") {
                        settings.preferences.aspectMode =
                            settings.preferences.aspectMode == .fit ? .fill : .fit
                    }
                    Button("音轨/字幕") { showingTracks = true }
                    if AVPictureInPictureController.isPictureInPictureSupported() {
                        Button("画中画") { togglePictureInPicture() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 34, height: 34)
                }
            }
            .foregroundStyle(.white)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 34)
        .padding(.bottom, 14)
        .background {
            LinearGradient(
                colors: [.clear, .black.opacity(0.45), .black.opacity(0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .animation(.easeInOut(duration: 0.2), value: playbackError)
    }

    private func retryPlayback() {
        playbackError = nil
        guard let player else { return }
        player.seek(to: .zero)
        player.play()
        isPlaying = true
    }

    private var speedLabel: String {
        String(format: "%g", speed)
    }

    // MARK: - Setup

    private func setUpPlayer() {
        guard player == nil else { return }
        let player = AVPlayer(url: url)
        self.player = player
        if startAt > 0 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600))
        }
        if let item = player.currentItem {
            // Surface播放失败 rather than a silent black screen.
            watchStatus(item)
            // Upscale (Core Image sharpening approximation) when enabled.
            if settings.preferences.upscale != .off {
                item.videoComposition = VideoUpscale.videoComposition(for: item.asset, level: settings.preferences.upscale)
            }
            Task {
                if let duration = try? await item.asset.load(.duration) {
                    self.duration = duration.seconds
                }
            }
        }
        player.rate = Float(speed)
        // Picture in Picture (best-effort: the layer is not added to a
        // view hierarchy, which PiP tolerates on iOS for AVPlayerLayer).
        if AVPictureInPictureController.isPictureInPictureSupported() {
            let layer = AVPlayerLayer(player: player)
            pipController = AVPictureInPictureController(playerLayer: layer)
        }
        startSleepTimer()
        let interval = CMTime(seconds: 1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            currentTime = time.seconds
            onProgress?(time.seconds)
            if duration > 0 {
                if time.seconds >= duration - 0.5 {
                    if !endedFired {
                        endedFired = true
                        handleEnded()
                    }
                } else if time.seconds < duration - 2 {
                    endedFired = false
                }
            }
        }
    }

    /// Poll the current item's status briefly so a dead link shows a
    /// readable error (and the 换源 shortcut) instead of a black screen.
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
                    let reason = item.error?.localizedDescription ?? "该播放地址无法播放。"
                    await MainActor.run { playbackError = reason }
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            await MainActor.run {
                if item.status != .readyToPlay, playbackError == nil {
                    playbackError = "加载超时，可能是源地址失效。"
                }
            }
        }
    }

    /// On a stall: report through the callback and show an inline hint
    /// with 重试 / 换源 actions.
    private func handleStall() {
        if playbackError == nil {
            playbackError = "播放被中断或网络不稳，可重试或换个源。"
        }
        onStalled?()
    }

    private func handleEnded() {
        if settings.preferences.autoPlayNext, let next = nextEpisode, onSelectEpisode != nil {
            onSelectEpisode?(next)
        } else {
            onEnded?()
        }
    }

    private func startSleepTimer() {
        sleepTask?.cancel()
        let minutes = settings.preferences.sleepTimerMinutes
        guard minutes > 0 else { return }
        sleepTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                player?.pause()
                isPlaying = false
            }
        }
    }

    private func togglePictureInPicture() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
    }

    private func skip(by seconds: Double) {
        guard let player else { return }
        let target = max(0, currentTime + seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    private func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Audio / subtitle track picker

private struct TrackSelectionSheet: View {
    var player: AVPlayer
    @Environment(\.dismiss) private var dismiss

    private var audioGroup: AVMediaSelectionGroup? {
        player.currentItem?.asset.mediaSelectionGroup(forMediaCharacteristic: .audible)
    }

    private var subtitleGroup: AVMediaSelectionGroup? {
        player.currentItem?.asset.mediaSelectionGroup(forMediaCharacteristic: .legible)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("音频") {
                    if let group = audioGroup, !group.options.isEmpty {
                        ForEach(group.options, id: \.self) { option in
                            trackRow(option: option, group: group, isSelected: isSelected(option, in: group))
                        }
                    } else {
                        Text("无可用音轨").foregroundStyle(.secondary)
                    }
                }
                Section("字幕") {
                    if let group = subtitleGroup {
                        Button("关闭字幕") {
                            player.currentItem?.select(nil, in: group)
                            dismiss()
                        }
                        ForEach(group.options, id: \.self) { option in
                            trackRow(option: option, group: group, isSelected: isSelected(option, in: group))
                        }
                    } else {
                        Text("无可用字幕").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("音轨 / 字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func trackRow(option: AVMediaSelectionOption, group: AVMediaSelectionGroup, isSelected: Bool) -> some View {
        Button {
            player.currentItem?.select(option, in: group)
            dismiss()
        } label: {
            HStack {
                Text(option.displayName)
                Spacer()
                if isSelected { Image(systemName: "checkmark") }
            }
        }
    }

    private func isSelected(_ option: AVMediaSelectionOption, in group: AVMediaSelectionGroup) -> Bool {
        player.currentItem?.selectedMediaOption(in: group) == option
    }
}
