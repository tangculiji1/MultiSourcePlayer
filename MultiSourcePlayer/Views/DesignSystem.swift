// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Shared design system (Yingxia / 映匣 visual language)
//
// Content-first surfaces after 映匣: a deep navy canvas, glass panels that
// let artwork show through, neutral (never tinted) selection states, poster
// tiles with the caption set *under* the artwork, and a dark editorial hero
// that runs under the status bar.
//
// Everything is built from system materials and dynamic colours, so light
// mode keeps working: the dark navy is only used in dark appearance.

// MARK: - Palette

/// Dynamic colour pair: one value for light appearance, one for dark.
extension Color {
    init(light: Color, dark: Color) {
        #if canImport(UIKit)
        self = Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
        #else
        self = light
        #endif
    }
}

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

    /// A glass panel: material fill, hairline edge, continuous corners.
    func glassPanel(_ cornerRadius: CGFloat = DSLayout.panelRadius, tint: Color? = nil) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    if let tint {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint.opacity(0.24))
                    }
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 0.6)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Page container: gutter on both sides, capped at a readable width.
    func pageContainer() -> some View {
        padding(.horizontal, DSLayout.gutter)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Button feedback

/// The press feedback 映匣 uses: the card dips slightly instead of
/// flashing a highlight, so artwork keeps its colour while being touched.
struct LiftButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.965

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

// MARK: - Section header

/// A shelf title: large semibold text, optional trailing "全部" action with
/// a chevron, as 映匣's Discover shelves use.
struct SectionHeaderView: View {
    var title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        Text(actionTitle)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, DSLayout.gutter)
    }
}

// MARK: - Artwork

/// Poster artwork: the cover when available, otherwise a deterministic
/// gradient with the title, so items without artwork still look deliberate.
/// A poster image that reads from the decoded-image cache
/// (`PosterImageCache` in CacheManager.swift) instead of AsyncImage,
/// so scrolling a poster grid back and forth never re-decodes the
/// same image. Shows `placeholder` while loading, `content(nil)` on
/// failure so the caller can fall back to its gradient.
struct CachedPosterImageView<Content: View, Placeholder: View>: View {
    var url: URL
    /// @ViewBuilder: callers branch on the image (e.g. a resizable
    /// `Image` on success, a gradient fallback on failure), and the
    /// two branches are different concrete view types. Without the
    /// result builder the compiler cannot unify them into one
    /// `Content` — that was the Archive failure of build #44.
    @ViewBuilder var content: (UIImage?) -> Content
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        Group {
            if loaded {
                content(image)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            // Cache hit: show it at once, no placeholder flash.
            // Cache miss: clear the old image first so a reused cell
            // never shows the previous poster's art while loading.
            if let cached = PosterImageCache.image(for: url) {
                image = cached.image
                loaded = true
            } else {
                loaded = false
                image = nil
                image = await PosterImageLoader.image(for: url)
                loaded = true
            }
        }
    }
}

struct PosterArtworkView: View {
    var item: MediaItem
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Group {
            if let url = item.coverURL {
                CachedPosterImageView(url: url) { image in
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        gradientFallback
                    }
                } placeholder: {
                    ZStack {
                        Palette.raised
                        ProgressView()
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

/// A wide (16:9) card for rails that show key art instead of a poster,
/// as 映匣's collection rail does.
struct LandscapeTileView: View {
    var item: MediaItem
    var width: CGFloat = 240
    var height: CGFloat = 135
    var caption: String? = nil
    /// 0...1 resume fraction, shown as a thin bar on the key art.
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                PosterArtworkView(item: item, width: width, height: height)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                if let first = item.tags.first {
                    Text(first)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.22), in: Capsule())
                        .padding(8)
                }
                if let progress, progress > 0, progress < 1 {
                    ProgressBarView(fraction: progress)
                        .padding(.horizontal, 7)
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
                    .lineLimit(1)
                Text(caption ?? item.kind.displayName)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Hero

/// Full-bleed editorial hero: paging key art, centred title, meta line,
/// two-line overview and a glass play button — 映匣's Discover banner.
struct HeroBannerView: View {
    var items: [MediaItem]
    var onSelect: (MediaItem) -> Void
    var height: CGFloat = 460

    @State private var index: Int = 0
    @State private var autoplay = true

    private let timer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            TabView(selection: $index) {
                ForEach(items.indices, id: \.self) { offset in
                    heroCard(items[offset], width: geo.size.width, height: height)
                        .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: geo.size.width, height: height)
            .overlay(alignment: .bottom) { dots(count: items.count) }
        }
        .frame(height: height)
        .onReceive(timer) { _ in
            guard autoplay, items.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.6)) {
                index = (index + 1) % items.count
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10).onChanged { _ in autoplay = false }
        )
    }

    private func heroCard(_ item: MediaItem, width: CGFloat, height: CGFloat) -> some View {
        Button { onSelect(item) } label: {
            ZStack(alignment: .bottom) {
                PosterArtworkView(item: item, width: width, height: height)
                // Two gradients: one for legibility, one scrim under the status bar.
                LinearGradient(
                    colors: [.black.opacity(0.45), .clear, .clear, .black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(spacing: 10) {
                    Text(item.title)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(metaText(item))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                    if let description = item.description {
                        Text(description)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.78))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 28)
                    }
                    HStack(spacing: 10) {
                        Label("播放", systemImage: "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(Palette.accent, in: Capsule())
                        Label("详情", systemImage: "info.circle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
                    }
                    .padding(.top, 4)
                }
                .padding(.bottom, 46)
                .frame(maxWidth: .infinity)
            }
            .clipped()
        }
        .buttonStyle(.plain)
    }

    private func metaText(_ item: MediaItem) -> String {
        var parts: [String] = []
        parts.append(item.tags.prefix(2).joined(separator: " / "))
        if let year = item.updatedAt.map({ Calendar.current.component(.year, from: $0) }) {
            parts.append(String(year))
        }
        if let rating = item.rating {
            parts.append(String(format: "★ %.1f", rating))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func dots(count: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<max(count, 1), id: \.self) { dot in
                Capsule()
                    .fill(dot == index ? Color.white : Color.white.opacity(0.35))
                    .frame(width: dot == index ? 16 : 6, height: 4)
                    .animation(.easeInOut(duration: 0.25), value: index)
            }
        }
        .padding(.bottom, 20)
    }
}

/// Thin resume progress bar.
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

/// A "continue watching" card: 16:9 key art, a resume bar and the
/// remaining time underneath.
struct ContinueWatchingCardView: View {
    var item: MediaItem
    var progress: PlaybackProgress?

    private var fraction: Double? {
        guard let progress, let duration = progress.duration, duration > 0 else { return nil }
        return progress.position / duration
    }

    private var remainingText: String {
        guard let progress else { return "" }
        if let duration = progress.duration, duration > 0 {
            let left = max(0, duration - progress.position)
            return "剩余 \(Int(left / 60)) 分钟"
        }
        return "已看 \(Int(progress.position / 60)) 分钟"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                PosterArtworkView(item: item, width: 168, height: 96)
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(.black.opacity(0.42), in: Circle())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let fraction {
                    ProgressBarView(fraction: fraction)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 5)
                }
            }
            .frame(width: 168, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: DSLayout.posterRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DSLayout.posterRadius, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.6)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(remainingText)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 168, alignment: .leading)
        .contentShape(Rectangle())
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

/// Local 1–5 star rating. Tapping a star sets the rating; tapping the
/// current rating again clears it.
struct StarRatingView: View {
    @Binding var rating: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    rating = (rating == star) ? 0 : star
                } label: {
                    Image(systemName: star <= rating ? "star.fill" : "star")
                        .foregroundStyle(star <= rating ? Palette.amber : Color.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
            if rating > 0 {
                Text("\(rating) 分")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A soft info card for explainers (demo content, offline notes…).
struct InfoCardView: View {
    var icon: String
    var title: String
    var message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.cyan)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
        .padding(.horizontal, DSLayout.gutter)
    }
}

// MARK: - Small shared bits

/// A glass icon tile used by the profile grid and settings rows.
struct IconTileView: View {
    var icon: String
    var title: String
    var detail: String? = nil
    var tint: Color = Palette.cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.56))
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
        .glassPanel()
    }
}

/// A labelled row inside a settings-style glass panel.
struct GlassRowView<Content: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            content
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Group container used by Settings: a titled glass panel of rows.
struct GlassSectionView<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                content
            }
            .glassPanel()
        }
        .padding(.horizontal, DSLayout.gutter)
    }
}
