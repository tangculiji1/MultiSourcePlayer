// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
//
// Extracted subset of MultiSourcePlayer/Views/DesignSystem.swift: only the pieces the
// grafted short-drama / plugin-manager / novel views use (Palette, DSLayout,
// ScreenBackdrop, ProgressBarView, PosterArtworkView, PosterCardView,
// SkeletonPosterGridView, EmptyStateView).
//
// Deliberately NOT grafted — yingxiaios already has them (same module, same name):
//   - `Color.init(light:dark:)`  -> App/GlassKit.swift:1764
//   - `LiftButtonStyle`         -> App/GlassKit.swift:607 (no-arg init; call sites changed to `LiftButtonStyle()`)
//   - `View.glassPanel(...)`    -> App/GlassKit.swift:391 (same no-arg call shape; keeping the old
//                                  copy would make `.glassPanel()` ambiguous)
// Deliberately NOT grafted — unused by the grafted views:
//   SectionHeaderView, LandscapeTileView, ContinueWatchingCardView, hero views,
//   StarRatingView, InfoCardView, CachedPosterImageView (needed CacheManager).

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Palette

enum Palette {
    /// The page canvas: 映匣's navy in dark mode, a cool paper white in light.
    static let canvas = Color(
        light: Color(red: 0.955, green: 0.965, blue: 0.985),
        dark: Color(red: 0.020, green: 0.035, blue: 0.090)
    )
    /// A slightly lifted plane used behind rails and grouped rows.
    static let surface = Color(
        light: Color(red: 0.915, green: 0.935, blue: 0.965),
        dark: Color(red: 0.075, green: 0.105, blue: 0.190)
    )
    static let raised = Color(
        light: Color(red: 0.885, green: 0.910, blue: 0.950),
        dark: Color(red: 0.130, green: 0.175, blue: 0.290)
    )
    /// Selection and prominent actions. A fixed grey rather than `.tint`,
    /// so a filled button never ends up white-on-white.
    static let accent = Color(light: Color(white: 0.12), dark: Color(white: 0.92))
    static let onAccent = Color(light: .white, dark: Color(white: 0.06))
    /// Decorative hues, for icon tiles and artwork placeholders only.
    static let cyan = Color(red: 0.30, green: 0.78, blue: 1.0)
    static let indigo = Color(red: 0.42, green: 0.50, blue: 1.0)
    static let teal = Color(red: 0.20, green: 0.84, blue: 0.80)
    static let amber = Color(red: 1.0, green: 0.76, blue: 0.30)
    static let rose = Color(red: 0.95, green: 0.38, blue: 0.42)
    /// Hairline stroke that gives glass panels an edge in both appearances.
    static let hairline = Color(light: Color.black.opacity(0.10), dark: Color.white.opacity(0.14))
}

// MARK: - Layout

enum DSLayout {
    /// Page gutter. 16 on a phone, matching 映匣's iPhone grid.
    static let gutter: CGFloat = 16
    /// Minimum poster width for the adaptive grid (three columns on a phone).
    static let posterMin: CGFloat = 104
    static let gridSpacing: CGFloat = 10
    static let gridRowSpacing: CGFloat = 18
    /// Space between a page's sections, and between a header and its content.
    static let sectionSpacing: CGFloat = 28
    static let headerSpacing: CGFloat = 12
    static let cardSpacing: CGFloat = 12
    /// Corner radii.
    static let posterRadius: CGFloat = 12
    static let panelRadius: CGFloat = 16
    static let heroRadius: CGFloat = 0

    static var posterColumns: [GridItem] {
        [GridItem(.adaptive(minimum: posterMin), spacing: gridSpacing, alignment: .top)]
    }
}

// MARK: - Surfaces

/// The app's background, edge to edge.
struct ScreenBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if scheme == .dark {
                ZStack {
                    Palette.canvas
                    // A faint cyan bloom from the top, as 映匣's navy canvas has.
                    RadialGradient(
                        colors: [Palette.indigo.opacity(0.18), .clear],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: 520
                    )
                    .blendMode(.plusLighter)
                }
            } else {
                Palette.canvas
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Fills the screen first, then paints the canvas behind it.
    func screenBackdrop() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ScreenBackdrop() }
    }

    /// Page container: gutter on both sides, capped at a readable width.
    func pageContainer() -> some View {
        padding(.horizontal, DSLayout.gutter)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Artwork

/// Poster artwork: the cover when available, otherwise a deterministic
/// gradient with the title, so items without artwork still look deliberate.
///
/// v2 rewrite: the v1 version read from `PosterImageCache` (CacheManager.swift,
/// NOT grafted). This version uses plain AsyncImage, so no cache dependency.
/// Scrolling a grid back and forth may re-fetch a poster; acceptable for v2.
struct PosterArtworkView: View {
    var item: MediaItem
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Group {
            if let url = item.coverURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        gradientFallback
                    default:
                        ZStack {
                            Palette.raised
                            ProgressView()
                        }
                    }
                }
            } else {
                gradientFallback
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }

    private var gradientFallback: some View {
        ZStack {
            LinearGradient(
                colors: gradientColors(for: item.id),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                Text(initials)
                    .font(.system(size: min(width, height) * 0.22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                if height > 120 {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 10)
                }
            }
        }
    }

    /// Two-character mark for the gradient placeholder, as 映匣's covers do.
    private var initials: String {
        let stripped = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = stripped.first else { return "播放" }
        let words = stripped.split(separator: " ")
        if words.count > 1, let second = words[1].first {
            return String(first).uppercased() + String(second).uppercased()
        }
        return String(first).uppercased()
    }

    /// Stable per-item gradient from a small palette.
    private func gradientColors(for id: String) -> [Color] {
        let palettes: [[Color]] = [
            [Palette.indigo, Palette.cyan],
            [Palette.teal, Palette.indigo],
            [Palette.rose, Palette.indigo],
            [Palette.amber, Palette.rose],
            [Palette.cyan, Palette.teal],
            [Color(red: 0.35, green: 0.25, blue: 0.55), Palette.indigo],
        ]
        var hash = 0
        for scalar in id.unicodeScalars { hash = hash &* 31 &+ Int(scalar.value) }
        return palettes[abs(hash) % palettes.count]
    }
}

struct ProgressBarView: View {
    var fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.30))
                Capsule()
                    .fill(.white.opacity(0.95))
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 3)
    }
}

/// A poster tile: 2:3-ish artwork with a hairline edge, caption underneath.
/// Used by the home rail, the video grid and the manga grid.
struct PosterCardView: View {
    var item: MediaItem
    var width: CGFloat = 160
    var height: CGFloat = 220
    /// 0...1 resume fraction, shown as a thin bar on the artwork.
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                PosterArtworkView(item: item, width: width, height: height)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.34)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                if let progress, progress > 0, progress < 1 {
                    ProgressBarView(fraction: progress)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: DSLayout.posterRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DSLayout.posterRadius, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.6)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(metaLine)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var metaLine: String {
        var parts: [String] = []
        if let year = item.updatedAt.map({ Calendar.current.component(.year, from: $0) }) {
            parts.append(String(year))
        }
        if let count = item.episodeCount { parts.append("\(count)集") }
        if let count = item.chapterCount { parts.append("\(count)话") }
        if parts.isEmpty { parts.append(item.kind.displayName) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Loading / empty states

/// Skeleton placeholders shown while a list is genuinely loading.
struct SkeletonPosterGridView: View {
    var count: Int = 6

    var body: some View {
        LazyVGrid(columns: DSLayout.posterColumns, spacing: DSLayout.gridSpacing) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: DSLayout.posterRadius, style: .continuous)
                        .fill(Palette.raised.opacity(0.6))
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Palette.raised.opacity(0.5))
                        .frame(width: 70, height: 10)
                }
                .redacted(reason: .placeholder)
            }
        }
        .padding(.horizontal, DSLayout.gutter)
    }
}

/// A consistent empty state: icon, title, message, optional action.
struct EmptyStateView: View {
    var icon: String
    var title: String
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Palette.accent, in: Capsule())
                    .foregroundStyle(Palette.onAccent)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassPanel()
        .padding(.horizontal, DSLayout.gutter)
    }
}
