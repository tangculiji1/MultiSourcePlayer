// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// Extracted subset of MultiSourcePlayer/Playback/PlaybackSettings.swift:
// only what the short-drama feed needs (PlaybackSettingsStore + preferences).
// NOT grafted: DanmakuOverlayView, VideoUpscale, AdSkip, SleepTimerOption
// (yingxiaios has its own danmaku / settings UI).

import Foundation
import SwiftUI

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

