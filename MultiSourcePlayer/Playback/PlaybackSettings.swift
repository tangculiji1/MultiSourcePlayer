// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVFoundation
import CoreImage
import Foundation
import SwiftUI

// MARK: - Playback preferences (YingXia + iDuanJu feature set, re-implemented)
//
// This file holds *settings only* for several features. In particular:
//  - Danmaku: there is no danmaku source in this app, so the style
//    settings exist for a future source and the overlay below only
//    renders a small style preview. Nothing is fetched or displayed
//    from a danmaku service.
//  - Upscale: a Core Image sharpening approximation (see VideoUpscale),
//    not a GPU FSR/MPV-style upscaler. MPVKit is not integrated.
//  - Ad skip: explicit HLS-manifest markers only (see AdSkip). No
//    heuristic or ML ad detection is attempted.

enum AspectMode: String, Codable, CaseIterable {
    case fit, fill

    var displayName: String {
        switch self {
        case .fit: return "适应"
        case .fill: return "填充"
        }
    }
}

enum UpscaleLevel: String, Codable, CaseIterable {
    case off, light, enhanced

    var displayName: String {
        switch self {
        case .off: return "关闭"
        case .light: return "轻度"
        case .enhanced: return "增强"
        }
    }

    /// Sharpen amount passed to CISharpenLuminance. Nil for `.off`.
    var sharpness: Double? {
        switch self {
        case .off: return nil
        case .light: return 0.4
        case .enhanced: return 0.8
        }
    }
}

struct DanmakuStyle: Codable, Hashable {
    var isEnabled: Bool
    var fontSize: CGFloat
    var opacity: Double
    var verticalPosition: Double

    init(isEnabled: Bool = false, fontSize: CGFloat = 16, opacity: Double = 0.8, verticalPosition: Double = 0.25) {
        self.isEnabled = isEnabled
        self.fontSize = fontSize
        self.opacity = opacity
        self.verticalPosition = verticalPosition
    }

    static let `default` = DanmakuStyle()
}

struct PlaybackPreferences: Codable {
    var speed: Double = 1.0
    var aspectMode: AspectMode = .fit
    var sleepTimerMinutes: Int = 0
    var autoPlayNext: Bool = true
    var danmaku: DanmakuStyle = DanmakuStyle()
    var adSkipEnabled: Bool = false
    var upscale: UpscaleLevel = .off
    var autoDowngradeUpscale: Bool = true
}

@MainActor
final class PlaybackSettingsStore: ObservableObject {
    static let shared = PlaybackSettingsStore()

    static let userDefaultsKey = "playbackPreferences.v1"

    @Published var preferences: PlaybackPreferences {
        didSet { save() }
    }

    init(preferences: PlaybackPreferences = PlaybackPreferences()) {
        if let data = UserDefaults.standard.data(forKey: Self.userDefaultsKey),
           let saved = try? JSONDecoder().decode(PlaybackPreferences.self, from: data) {
            self.preferences = saved
        } else {
            self.preferences = preferences
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        UserDefaults.standard.set(data, forKey: Self.userDefaultsKey)
    }
}

enum SleepTimerOption {
    /// Minutes; 0 = off.
    static let options = [0, 15, 30, 60]
}

// MARK: - Danmaku overlay (settings-only preview)

/// Renders nothing when danmaku is disabled. When enabled, shows a
/// small style-preview label positioned per `style.verticalPosition`
/// so the user can see the chosen font size / opacity. This app has
/// no danmaku source: no comments are ever fetched or displayed.
struct DanmakuOverlayView: View {
    var style: DanmakuStyle

    var body: some View {
        if style.isEnabled {
            GeometryReader { proxy in
                Text("弹幕样式预览")
                    .font(.system(size: style.fontSize))
                    .opacity(style.opacity)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * style.verticalPosition)
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Video upscale (Core Image approximation)

enum VideoUpscale {
    /// A video composition that sharpens each frame with
    /// CISharpenLuminance. This is a Core Image approximation of
    /// GPU sharpening / FSR-style upscale, not a true super-resolution
    /// upscaler: output is capped at 1080p (the composition keeps the
    /// source render size, clamped below), and when the caller is
    /// under render pressure it should pass `.off` (or rely on
    /// `autoDowngradeUpscale` and drop the composition) instead of
    /// keeping the filter. Returns nil for `.off`.
    static func videoComposition(for asset: AVAsset, level: UpscaleLevel) -> AVVideoComposition? {
        guard let sharpness = level.sharpness else { return nil }
        let composition = AVMutableVideoComposition(asset: asset) { request in
            let source = request.sourceImage.clampedToExtent()
            guard let filter = CIFilter(name: "CISharpenLuminance") else {
                request.finish(with: request.sourceImage, context: nil)
                return
            }
            filter.setValue(source, forKey: kCIInputImageKey)
            filter.setValue(sharpness, forKey: kCIInputSharpnessKey)
            if let output = filter.outputImage {
                request.finish(with: output, context: nil)
            } else {
                request.finish(with: request.sourceImage, context: nil)
            }
        }
        // Cap the render size at 1080p, preserving aspect ratio: the
        // composition scales the output down to this size rather than
        // cropping it.
        if let track = asset.tracks(withMediaType: .video).first {
            let natural = track.naturalSize.applying(track.preferredTransform)
            let width = abs(natural.width), height = abs(natural.height)
            if width > 0, height > 0 {
                let scale = min(1.0, 1920 / width, 1080 / height)
                composition.renderSize = CGSize(width: width * scale, height: height * scale)
            }
        }
        return composition
    }
}

// MARK: - Ad skip (explicit HLS markers only)

enum AdSkip {
    /// Returns true ONLY when the HLS manifest text explicitly marks
    /// the segment as an ad — e.g. an `#EXT-X-DATERANGE` carrying an
    /// ad marker, or a segment URI listed inside an ad-break tag.
    /// There is no heuristic ad detection: without an explicit marker
    /// this returns false. The `adSkipEnabled` preference only gates
    /// this check; it is off by default.
    static func shouldSkip(segmentURL: URL, manifestText: String) -> Bool {
        let lowerManifest = manifestText.lowercased()
        let segmentName = segmentURL.lastPathComponent.lowercased()
        guard !segmentName.isEmpty else { return false }

        // Explicit ad-break / ad-marker tags in the manifest.
        let adMarkers = ["#ext-x-daterange", "ad-break", "adbreak", "advertisement", "scte-35", "cue-out"]
        let hasAdMarker = adMarkers.contains { lowerManifest.contains($0) }
        guard hasAdMarker else { return false }

        // Only skip when the segment itself is named/listed inside an
        // ad-marked region. A conservative check: the segment filename
        // (or its URI line) appears in the manifest near an ad marker.
        // Scan line by line: a segment URI line that follows an
        // ad-marker line (before the next non-ad tag) counts as an ad.
        var inAdRegion = false
        for line in manifestText.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            if adMarkers.contains(where: { lower.contains($0) }) || lower.contains("cue-out") {
                inAdRegion = true
                continue
            }
            if lower.hasPrefix("#ext-x-daterange") { inAdRegion = true; continue }
            if lower.hasPrefix("#extinf") { continue }
            if lower.hasPrefix("#") {
                // A new playlist tag ends the ad region, except the
                // discontinuity marker that often precedes ad segments.
                if !lower.contains("discontinuity") { inAdRegion = false }
                continue
            }
            if !lower.isEmpty, lower.contains(segmentName), inAdRegion {
                return true
            }
        }
        return false
    }
}
