// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import SwiftUI

// MARK: - Shared design system
//
// Native SwiftUI only, no third-party dependencies. Everything here
// uses system colors and semantic styles, so it looks right in both
// light and dark mode: cards are secondary-system-background with a
// soft shadow, text is primary/secondary, and poster gradients are
// black-based overlays that work over any artwork.

/// A section title with an optional trailing action ("全部 >").
struct SectionHeaderView: View {
    var title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3)
                .bold()
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline)
            }
        }
        .padding(.horizontal)
    }
}

/// Poster artwork: the cover image when available, otherwise a
/// deterministic gradient with the title, so items without artwork
/// (e.g. Big Buck Bunny) still look deliberate instead of empty.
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
                    case .empty:
                        ZStack {
                            Color.secondary.opacity(0.2)
                            ProgressView()
                        }
                    @unknown default:
                        gradientFallback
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
            VStack(spacing: 6) {
                Image(systemName: "play.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.85))
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 8)
            }
        }
    }

    /// Stable per-item gradient from a small palette.
    private func gradientColors(for id: String) -> [Color] {
        let palettes: [[Color]] = [
            [.indigo, .purple],
            [.teal, .blue],
            [.orange, .red],
            [.green, .teal],
            [.pink, .purple],
            [.blue, .indigo],
        ]
        var hash = 0
        for scalar in id.unicodeScalars { hash = hash &* 31 &+ Int(scalar.value) }
        return palettes[abs(hash) % palettes.count]
    }
}

/// A poster card: artwork, title and meta line, with a soft shadow.
/// Used for the home rails, the video grid and the manga grid.
struct PosterCardView: View {
    var item: MediaItem
    var width: CGFloat = 160
    var height: CGFloat = 220
    /// 0...1 resume fraction, shown as a thin bar when present.
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                PosterArtworkView(item: item, width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 3)
                // Bottom gradient + title over the artwork.
                LinearGradient(
                    colors: [.clear, .black.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline)
                        .bold()
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    metaLine
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                    if let progress, progress > 0, progress < 1 {
                        ProgressBarView(fraction: progress)
                            .padding(.top, 4)
                    }
                }
                .padding(8)
            }
            .frame(width: width, height: height)
            if let author = item.author {
                Text(author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private var metaLine: some View {
        HStack(spacing: 4) {
            Text(item.kind.displayName)
            if let year = item.updatedAt.map({ Calendar.current.component(.year, from: $0) }) {
                Text("· \(String(year))")
            }
            if let count = item.episodeCount {
                Text("· \(count)集")
            }
            if let count = item.chapterCount {
                Text("· \(count)话")
            }
        }
    }
}

/// Large featured banner: paging hero cards with a gradient, title,
/// description, genre tags and a play button.
struct HeroBannerView: View {
    var items: [MediaItem]
    var onSelect: (MediaItem) -> Void

    var body: some View {
        TabView {
            ForEach(items) { item in
                Button { onSelect(item) } label: {
                    ZStack(alignment: .bottomLeading) {
                        PosterArtworkView(item: item, width: 400, height: 300)
                            .frame(maxWidth: .infinity)
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.85)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        VStack(alignment: .leading, spacing: 8) {
                            Text("精选推荐")
                                .font(.caption)
                                .bold()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.white.opacity(0.25), in: Capsule())
                                .foregroundStyle(.white)
                            Text(item.title)
                                .font(.title2)
                                .bold()
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            if let description = item.description {
                                Text(description)
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.85))
                                    .lineLimit(2)
                            }
                            HStack(spacing: 6) {
                                ForEach(item.tags.prefix(3), id: \.self) { tag in
                                    Text(tag)
                                        .font(.caption)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(.white.opacity(0.2), in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                if let author = item.author {
                                    Text(author)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            Label("立即播放", systemImage: "play.fill")
                                .font(.subheadline)
                                .bold()
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(.white, in: Capsule())
                                .foregroundStyle(.black)
                        }
                        .padding()
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .tabViewStyle(.page)
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }
}

/// Thin resume progress bar.
struct ProgressBarView: View {
    var fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.35))
                Capsule()
                    .fill(.white)
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
    }
}

/// A "continue watching" card: poster, title and a resume bar.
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
            PosterCardView(item: item, width: 160, height: 110, progress: fraction)
            Text(remainingText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Genre filter chips in a horizontal scroll row.
struct GenreChipRowView: View {
    var genres: [String]
    @Binding var selected: String
    var onSelect: ((String) -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(genres, id: \.self) { genre in
                    Button {
                        selected = genre
                        onSelect?(genre)
                    } label: {
                        Text(genre)
                            .font(.subheadline)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(selected == genre ? Color.accentColor : Color.secondary.opacity(0.15))
                            .foregroundStyle(selected == genre ? .white : .primary)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal)
        }
    }
}

/// Skeleton placeholders shown while a list is genuinely loading.
struct SkeletonPosterGridView: View {
    var count: Int = 6

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.secondary.opacity(0.25))
                        .frame(height: 220)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.25))
                        .frame(width: 120, height: 14)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.secondary.opacity(0.2))
                        .frame(width: 80, height: 12)
                }
                .redacted(reason: .placeholder)
            }
        }
        .padding(.horizontal)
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
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}

/// Local 1–5 star rating. Tapping a star sets the rating; tapping
/// the current rating again clears it.
struct StarRatingView: View {
    @Binding var rating: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    rating = (rating == star) ? 0 : star
                } label: {
                    Image(systemName: star <= rating ? "star.fill" : "star")
                        .foregroundStyle(star <= rating ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
            }
            if rating > 0 {
                Text("\(rating) 分")
                    .font(.caption)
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
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).bold()
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }
}
