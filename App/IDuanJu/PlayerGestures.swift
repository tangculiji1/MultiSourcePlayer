// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - Player gestures (iDuanJu feature set, re-implemented)
//
// Small, compile-safe gesture modifiers for the video players. Each
// modifier does one thing; `playerGestures(...)` combines them. The
// caller owns the behaviour (seeking, speed, brightness/volume); the
// modifiers only translate gestures into the supplied closures.

// MARK: - Shared gesture state

@MainActor
final class PlayerGestureState: ObservableObject {
    @Published var isLongPressing = false
    @Published var brightness: Double
    @Published var volume: Double
    @Published var zoomFill: Bool = false

    init() {
        self.brightness = Double(UIScreen.main.brightness)
        self.volume = Double(AVAudioSession.sharedInstance().outputVolume)
    }
}

// MARK: - Volume helper (best-effort)

/// Sets the system volume through an MPVolumeView slider. The slider
/// only affects the system volume when its MPVolumeView is part of a
/// visible view hierarchy; a transient view (as used here) may have no
/// effect on some iOS versions. Callers should treat the returned
/// Bool as "slider found", not as "volume changed": when it returns
/// false, only the published `volume` value in `PlayerGestureState`
/// is updated. No private API is used.
@MainActor
private enum SystemVolume {
    static func set(_ value: Double) -> Bool {
        let volumeView = MPVolumeView()
        guard let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first else {
            return false
        }
        slider.value = Float(min(max(value, 0), 1))
        return true
    }
}

// MARK: - Double-tap seek (left/right halves)

struct DoubleTapSeekModifier: ViewModifier {
    var onSeekLeft: () -> Void
    var onSeekRight: () -> Void

    func body(content: Content) -> some View {
        content.overlay {
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onSeekLeft() }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onSeekRight() }
            }
        }
    }
}

// MARK: - Long-press 2x speed

struct LongPressSpeedModifier: ViewModifier {
    var onLongPressChanged: (Bool) -> Void

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.3)
                .onChanged { _ in onLongPressChanged(true) }
                .onEnded { _ in onLongPressChanged(false) }
        )
    }
}

// MARK: - Vertical drag: brightness (left) / volume (right)

struct BrightnessVolumeDragModifier: ViewModifier {
    @ObservedObject var state: PlayerGestureState
    var onBrightnessChanged: (Double) -> Void
    var onVolumeChanged: (Double) -> Void

    @State private var viewWidth: CGFloat = 0
    @State private var dragStartBrightness: Double?
    @State private var dragStartVolume: Double?

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { viewWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { newValue in viewWidth = newValue }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        let isLeft = viewWidth > 0
                            ? value.startLocation.x < viewWidth / 2
                            : value.startLocation.x < UIScreen.main.bounds.width / 2
                        // Vertical drag only; ignore mostly-horizontal drags.
                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                        let delta = -Double(value.translation.height) / 200
                        if isLeft {
                            let start = dragStartBrightness ?? state.brightness
                            if dragStartBrightness == nil { dragStartBrightness = start }
                            let next = min(max(start + delta, 0), 1)
                            state.brightness = next
                            UIScreen.main.brightness = CGFloat(next)
                            onBrightnessChanged(next)
                        } else {
                            let start = dragStartVolume ?? state.volume
                            if dragStartVolume == nil { dragStartVolume = start }
                            let next = min(max(start + delta, 0), 1)
                            state.volume = next
                            _ = SystemVolume.set(next)
                            onVolumeChanged(next)
                        }
                    }
                    .onEnded { _ in
                        dragStartBrightness = nil
                        dragStartVolume = nil
                    }
            )
    }
}

// MARK: - Pinch zoom fit/fill

struct PinchZoomModifier: ViewModifier {
    @ObservedObject var state: PlayerGestureState
    var onPinchToggle: () -> Void

    @State private var hasToggled = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            MagnificationGesture()
                .onChanged { scale in
                    guard !hasToggled else { return }
                    if scale > 1.25 || scale < 0.8 {
                        hasToggled = true
                        state.zoomFill.toggle()
                        onPinchToggle()
                    }
                }
                .onEnded { _ in hasToggled = false }
        )
    }
}

// MARK: - Combined modifier

extension View {
    /// All player gestures at once. Each closure is called on the
    /// relevant gesture; the caller applies the effect (seek, speed,
    /// brightness/volume, aspect toggle) to its own player.
    func playerGestures(
        state: PlayerGestureState,
        onSeekLeft: @escaping () -> Void,
        onSeekRight: @escaping () -> Void,
        onLongPressChanged: @escaping (Bool) -> Void,
        onBrightnessChanged: @escaping (Double) -> Void = { _ in },
        onVolumeChanged: @escaping (Double) -> Void = { _ in },
        onPinchToggle: @escaping () -> Void = {}
    ) -> some View {
        self
            .modifier(DoubleTapSeekModifier(onSeekLeft: onSeekLeft, onSeekRight: onSeekRight))
            .modifier(LongPressSpeedModifier(onLongPressChanged: onLongPressChanged))
            .modifier(BrightnessVolumeDragModifier(state: state, onBrightnessChanged: onBrightnessChanged, onVolumeChanged: onVolumeChanged))
            .modifier(PinchZoomModifier(state: state, onPinchToggle: onPinchToggle))
    }
}
