// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
//
// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
//
// KSPlayerEngine.swift
//
// The playback core that 映匣 uses: KSPlayer's FFmpeg decoder with a VideoToolbox
// hardware path and Metal rendering, instead of AVFoundation's AVPlayer. KSPlayer
// ships as a binary that only carries simulator, macOS and tvOS slices, so its
// source (the last pre-binary revision, be7f60d) is vendored under Vendor/KSPlayer
// and compiled into the app; FFmpegKit 9.0.2 arrives through SPM and does ship an
// ios-arm64 slice.
//
// The engine exists so the SwiftUI screens never touch KSPlayer directly: they ask
// for time, duration, buffered position, rate, volume and a render view, and the
// same surface keeps working if KSPlayer falls back from its FFmpeg player to
// the AVPlayer-backed one.

import AVFoundation
import Foundation
import KSPlayer
import SwiftUI
import UIKit

@MainActor
final class KSPlayerEngine: NSObject, ObservableObject {
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var buffered: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var isLoading = true
    private(set) var bufferingProgress = 0
    private(set) var failure: String?
    private(set) var didReachEnd = false
    /// True once the player has actually produced a frame
    /// (`.bufferFinished`). An "ended" that arrives without any frame
    /// means the address opened as an empty/zero-duration media — it
    /// must NOT be treated as "played through", or the UI's
    /// auto-advance walks the whole episode list one open/close at a
    /// time and never shows an error. See `player(layer:state:)`.
    private(set) var didProduceFrame = false
    private(set) var naturalSize = CGSize.zero
    /// True once KSPlayer's own FFmpeg player is the one decoding; it flips to
    /// false only if KSPlayer falls back to its AVFoundation implementation.
    private(set) var isFFmpegBacked = true
    /// Anything that changes playback state bumps this, and views subscribe to
    /// it alone instead of a handful of publishers firing at 0.1 s each.
    @Published private(set) var revision = 0

    let url: URL
    let options: KSOptions
    private(set) var layer: KSPlayerLayer

    /// Called once when the item plays through to the end.
    var endHandler: (() -> Void)?

    /// Watchdog for a player that never produces a frame or an error:
    /// some stream addresses stall in `.preparing`/`.buffering` forever
    /// (server accepts the connection but never sends data, or the
    /// address needs headers the request did not carry). Without this
    /// the player screen spins forever with no error and no retry.
    /// Fires once, 25 s after init, unless the first frame arrived
    /// (`.bufferFinished`) or the engine was shut down first.
    private var watchdogTask: Task<Void, Never>?

    /// Suppresses the 0.1 s clock while the seek bar owns the position.
    private var scrubbing = false
    /// Fill/fit survives KSPlayer swapping its player implementation, which
    /// resets `contentMode` back to fit.
    private var desiredFills = false

    /// - Parameters:
    ///   - headers: request headers the stream needs (e.g. the Referer /
    ///     User-Agent a spider's `play` returns). Referer and User-Agent
    ///     go through KSOptions' own setters; anything else is sent as
    ///     FFmpeg's `headers` option. Empty by default.
    init(url: URL, startAt: TimeInterval = 0, autoPlay: Bool = true, headers: [String: String] = [:]) {
        // 映匣 plays through KSMEPlayer (FFmpeg + VideoToolbox + Metal). Make that
        // the first choice and leave KSAVPlayer as the fallback so a stream the
        // FFmpeg path cannot open still plays.
        KSOptions.firstPlayerType = KSMEPlayer.self
        KSOptions.secondPlayerType = KSAVPlayer.self

        let options = KSOptions()
        options.isAccurateSeek = true
        options.isSeekedAutoPlay = true
        // 3 seconds of forward buffer before the first frame: short
        // enough that playback starts quickly, long enough to absorb
        // jitter on home Wi-Fi. `maxBufferDuration` below still lets
        // the buffer grow to 45 s once playback is under way.
        options.preferredForwardBufferDuration = 3
        options.maxBufferDuration = 45
        options.registerRemoteControll = false
        options.startPlayTime = max(0, startAt)
        options.autoSelectEmbedSubtitle = true
        options.formatContextOptions["rw_timeout"] = 20_000_000
        if let referer = headers["Referer"] ?? headers["referer"] { options.referer = referer }
        if let userAgent = headers["User-Agent"] ?? headers["user-agent"] { options.userAgent = userAgent }
        let extra = headers.filter {
            $0.key.lowercased() != "referer" && $0.key.lowercased() != "user-agent"
        }
        if !extra.isEmpty {
            options.formatContextOptions["headers"] = extra
                .map { "\($0.key): \($0.value)" }
                .joined(separator: "\r\n")
        }
        self.options = options
        self.url = url
        self.layer = KSPlayerLayer(url: url, isAutoPlay: false, options: options, delegate: nil)
        super.init()
        layer.delegate = self
        layer.player.contentMode = .scaleAspectFit
        layer.player.playbackVolume = 1.0
        if autoPlay { play() }
        armWatchdog()
    }

    /// Arm (or re-arm, after a retry) the 25 s stall watchdog: if the
    /// player still hasn't produced a frame or an error by then, the
    /// screen would otherwise spin forever with no way out.
    private func armWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard let self, !Task.isCancelled else { return }
            guard isLoading, failure == nil, !didReachEnd else { return }
            failure = "加载超时：这个地址一直没有出画面，请检查网络或换个源试试。"
            isLoading = false
            layer.stop()
            bump()
        }
    }

    /// Clear a recorded failure (watchdog timeout or decode error) so
    /// the same URL can be tried again. `play()` refuses to start
    /// while `failure` is set, so the view's retry button needs this;
    /// the watchdog is re-armed so a second stall also fails visibly.
    func retryAfterFailure() {
        failure = nil
        isLoading = true
        didReachEnd = false
        didProduceFrame = false
        bump()
        armWatchdog()
        layer.seek(time: 0, autoPlay: true) { _ in }
        play()
    }

    // MARK: Transport

    func play() {
        guard failure == nil else { return }
        layer.play()
    }

    func pause() {
        layer.pause()
    }

    func stop() {
        layer.stop()
    }

    /// AVPlayer-compatible seek used by the page's transports.
    func seek(to time: CMTime) {
        seek(toSeconds: time.seconds)
    }

    func seek(toSeconds seconds: TimeInterval, completion: ((Bool) -> Void)? = nil) {
        guard seconds.isFinite, seconds >= 0 else { return }
        currentTime = seconds
        layer.seek(time: seconds, autoPlay: isPlaying || duration == 0) { finished in
            completion?(finished)
        }
    }

    var rate: Float {
        get { layer.player.playbackRate }
        set {
            let clamped = min(max(newValue, 0.25), 3.0)
            layer.player.playbackRate = clamped
        }
    }

    var volume: Float {
        get { layer.player.playbackVolume }
        set { layer.player.playbackVolume = min(max(newValue, 0), 1) }
    }

    var fills: Bool {
        layer.player.contentMode == .scaleAspectFill
    }

    func setFills(_ on: Bool) {
        desiredFills = on
        layer.player.contentMode = on ? .scaleAspectFill : .scaleAspectFit
    }

    func setPip(_ on: Bool) {
        layer.isPipActive = on
    }

    var pipActive: Bool { layer.isPipActive }

    /// The view KSPlayer renders into. It can be swapped when the engine falls
    /// back from FFmpeg to the AVFoundation player, so callers should read it
    /// through `currentRenderView` rather than caching it.
    var currentRenderView: UIView? { layer.player.view }

    var tracks: [MediaPlayerTrack] {
        layer.player.tracks(mediaType: .video) + layer.player.tracks(mediaType: .audio)
    }

    var subtitleTracks: [MediaPlayerTrack] {
        layer.player.tracks(mediaType: .subtitle)
    }

    func select(_ track: MediaPlayerTrack) {
        layer.player.select(track: track)
    }

    func shutdown() {
        endHandler = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        layer.stop()
        layer.delegate = nil
        bump()
    }

    private func bump() {
        revision &+= 1
    }
}

// MARK: - KSPlayerLayerDelegate

extension KSPlayerEngine: KSPlayerLayerDelegate {
    func player(layer: KSPlayerLayer, state: KSPlayerState) {
        switch state {
        case .initialized, .preparing:
            isLoading = true
            isPlaying = false
        case .readyToPlay:
            isLoading = true
        case .buffering:
            isLoading = true
        case .bufferFinished:
            isLoading = false
            isPlaying = true
            didProduceFrame = true
            naturalSize = layer.player.naturalSize
            isFFmpegBacked = layer.player is KSMEPlayer
            // First frame arrived: the stall watchdog has done its job.
            watchdogTask?.cancel()
            watchdogTask = nil
        case .paused:
            isLoading = false
            isPlaying = false
        case .playedToTheEnd:
            isLoading = false
            isPlaying = false
            if !didReachEnd {
                didReachEnd = true
                if didProduceFrame {
                    endHandler?()
                } else if failure == nil {
                    // Ended without ever showing a frame: the address
                    // is empty or unplayable, not a video that played
                    // through. Report it instead of letting the UI
                    // auto-advance to the next episode (which ends the
                    // same way, so the player walks the whole list).
                    failure = "这个源打不开：地址没有出画面，请换个源试试。"
                }
            }
        case .error:
            isLoading = false
            isPlaying = false
            if failure == nil { failure = "这个源在当前播放器上打不开。" }
        }
        if layer.player.contentMode != (desiredFills ? .scaleAspectFill : .scaleAspectFit) {
            layer.player.contentMode = desiredFills ? .scaleAspectFill : .scaleAspectFit
        }
        bufferingProgress = layer.bufferingProgress
        bump()
    }

    func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) {
        if !scrubbing {
            self.currentTime = max(0, currentTime)
        }
        if totalTime.isFinite, totalTime > 0 { duration = totalTime }
        buffered = max(buffered, layer.player.playableTime)
        if naturalSize == .zero { naturalSize = layer.player.naturalSize }
        bump()
    }

    func player(layer: KSPlayerLayer, finish error: Error?) {
        if let error {
            failure = Self.describe(error)
        }
        bump()
    }

    func player(layer: KSPlayerLayer, bufferedCount: Int, consumeTime: TimeInterval) {
        bufferingProgress = layer.bufferingProgress
        bump()
    }
}

extension KSPlayerEngine {
    var isScrubbingInternally: Bool {
        get { scrubbing }
        set { scrubbing = newValue }
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSOSStatusErrorDomain || ns.domain.contains("FFmpeg") {
            return "解码失败（\(ns.code)）：\(ns.localizedDescription)"
        }
        return ns.localizedDescription
    }
}

// MARK: - Render surface

/// Hosts KSPlayer's own render view. KSPlayer replaces `layer.player.view` when
/// it falls back between its FFmpeg and AVFoundation players, so this container
/// re-parents whatever view the engine currently exposes instead of freezing
/// the first one.
struct MSPKSPlayerSurface: UIViewRepresentable {
    @ObservedObject var engine: KSPlayerEngine

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        attach(in: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        attach(in: container)
    }

    private func attach(in container: UIView) {
        guard let view = engine.currentRenderView else { return }
        if view.superview === container, container.subviews.count == 1 { return }
        for sub in container.subviews where sub !== view { sub.removeFromSuperview() }
        if view.superview !== container {
            view.removeFromSuperview()
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                view.topAnchor.constraint(equalTo: container.topAnchor),
                view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
    }
}
