// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation

// MARK: - Built-in public-domain library
//
// The app's only bundled content source. Everything here is public
// domain, served from the Internet Archive (videos) and the GITenberg
// mirror of Project Gutenberg (books). No pirated source, no CMS
// address and no subscription link is bundled anywhere in the app.
//
// URL policy: every URL in this file was verified with `curl -I`
// (HTTP 200) on 2026-12-01 before being written here. Two
// substitutions were made on that day and are recorded honestly:
//  - The Blender open movies are mirrored on archive.org instead of
//    Google's public sample bucket, because the bucket returns 403
//    from some networks (including the machine that verified these
//    links). The archive.org copies are the same films.
//  - Project Gutenberg's own site (gutenberg.org) was down for
//    maintenance on 2026-12-01, and the Internet Archive `_djvu.txt`
//    copies of Pride and Prejudice and Moby-Dick returned 401. The
//    books below are therefore fetched from GITenberg
//    (github.com/GITenberg), which mirrors the exact Gutenberg texts.
//    The canonical Gutenberg ebook numbers are kept in `gutenbergId`
//    so the official links can be rebuilt at any time:
//    https://www.gutenberg.org/ebooks/<gutenbergId>

/// A public-domain book available for online download + offline reading.
struct PublicDomainBook: Hashable, Identifiable {
    var id: String { String(gutenbergId) }
    var title: String
    var author: String
    var year: Int
    var gutenbergId: Int
    var textURL: URL
    var blurb: String
}

enum PublicDomainLibrary {
    /// Identifies items that come from this built-in library (rather
    /// than from a plugin) in `MediaStore`, history and downloads.
    static let pluginId = "builtin.public-domain"

    /// Genres used by the home / video genre filter chips.
    static let genres = ["全部", "动画", "科幻", "奇幻", "恐怖", "喜剧", "经典", "默片", "短片"]

    /// Public-domain films. One episode per film (the film itself).
    static let videos: [MediaItem] = [
        MediaItem(
            id: "pd-big-buck-bunny",
            pluginId: pluginId,
            kind: .video,
            title: "Big Buck Bunny",
            author: "Blender Foundation",
            coverURL: nil,
            description: "Blender Institute 出品的开源动画短片：一只大兔子向三只总欺负他的小动物复仇。CC 协议开源电影。",
            tags: ["动画", "喜剧", "家庭"],
            episodeCount: 1,
            updatedAt: date(year: 2008, month: 5, day: 31)
        ),
        MediaItem(
            id: "pd-sintel",
            pluginId: pluginId,
            kind: .video,
            title: "Sintel",
            author: "Blender Foundation",
            coverURL: URL(string: "https://archive.org/download/Sintel/__ia_thumb.jpg"),
            description: "Blender Institute 的开源奇幻电影：少女 Sintel 穿越雪原寻找她儿时的龙朋友。",
            tags: ["动画", "奇幻", "冒险"],
            episodeCount: 1,
            updatedAt: date(year: 2010, month: 9, day: 27)
        ),
        MediaItem(
            id: "pd-tears-of-steel",
            pluginId: pluginId,
            kind: .video,
            title: "Tears of Steel",
            author: "Blender Foundation",
            coverURL: URL(string: "https://archive.org/download/satplus-tears-of-steel/__ia_thumb.jpg"),
            description: "Blender Institute 的开源科幻短片：阿姆斯特丹，一群科学家试图改写过去，拯救被机器人毁灭的世界。",
            tags: ["动画", "科幻"],
            episodeCount: 1,
            updatedAt: date(year: 2012, month: 9, day: 26)
        ),
        MediaItem(
            id: "pd-elephants-dream",
            pluginId: pluginId,
            kind: .video,
            title: "Elephants Dream",
            author: "Blender Foundation",
            coverURL: URL(string: "https://archive.org/download/ElephantsDream/__ia_thumb.jpg"),
            description: "世界上第一部开源电影：Proog 和 Emo 穿越一台无限延伸的神秘机器。",
            tags: ["动画", "奇幻"],
            episodeCount: 1,
            updatedAt: date(year: 2006, month: 5, day: 24)
        ),
        MediaItem(
            id: "pd-night-of-the-living-dead",
            pluginId: pluginId,
            kind: .video,
            title: "Night of the Living Dead",
            author: "George A. Romero",
            coverURL: URL(string: "https://archive.org/download/night-of-the-living-dead-1968/__ia_thumb.jpg"),
            description: "1968 年公有领域恐怖片：僵尸片的开山之作。七个陌生人被困在宾夕法尼亚一间农舍里，抵御活死人的围攻。",
            tags: ["恐怖", "经典"],
            episodeCount: 1,
            updatedAt: date(year: 1968, month: 10, day: 1)
        ),
        MediaItem(
            id: "pd-the-general",
            pluginId: pluginId,
            kind: .video,
            title: "The General",
            author: "Buster Keaton",
            coverURL: URL(string: "https://archive.org/download/TheGeneral/__ia_thumb.jpg"),
            description: "1926 年巴斯特·基顿默片喜剧经典：火车司机约翰尼追回被北方军偷走的火车车头和未婚妻。",
            tags: ["喜剧", "经典", "默片"],
            episodeCount: 1,
            updatedAt: date(year: 1926, month: 12, day: 31)
        ),
        MediaItem(
            id: "pd-nosferatu",
            pluginId: pluginId,
            kind: .video,
            title: "Nosferatu",
            author: "F. W. Murnau",
            coverURL: URL(string: "https://archive.org/download/nosferatu.-1922/__ia_thumb.jpg"),
            description: "1922 年德国表现主义默片：吸血鬼诺斯费拉图伯爵的恐怖故事，影史第一部吸血鬼电影。",
            tags: ["恐怖", "经典", "默片"],
            episodeCount: 1,
            updatedAt: date(year: 1922, month: 3, day: 4)
        ),
        MediaItem(
            id: "pd-metropolis",
            pluginId: pluginId,
            kind: .video,
            title: "Metropolis",
            author: "Fritz Lang",
            coverURL: URL(string: "https://archive.org/download/metropolis-lang/__ia_thumb.jpg"),
            description: "1927 年弗里茨·朗科幻默片巨作：未来都市 Metropolis 贫富两极分化，工人之子与先知之女试图弥合裂痕。",
            tags: ["科幻", "经典", "默片"],
            episodeCount: 1,
            updatedAt: date(year: 1927, month: 1, day: 10)
        ),
        MediaItem(
            id: "pd-a-trip-to-the-moon",
            pluginId: pluginId,
            kind: .video,
            title: "A Trip to the Moon",
            author: "Georges Méliès",
            coverURL: URL(string: "https://archive.org/download/a-rip-to-te-o-wth-tinting/__ia_thumb.jpg"),
            description: "1902 年乔治·梅里爱科幻短片（手工上色版）：一群天文学家坐炮弹登上月球，影史第一部科幻电影。",
            tags: ["科幻", "经典", "默片", "短片"],
            episodeCount: 1,
            updatedAt: date(year: 1902, month: 9, day: 1)
        ),
    ]

    /// The single episode (the film itself) for a built-in video.
    static func episodes(for mediaId: String) -> [Episode] {
        guard let item = videos.first(where: { $0.id == mediaId }),
              let url = playURL(for: mediaId) else {
            return []
        }
        return [Episode(
            id: mediaId + "-0",
            mediaId: mediaId,
            index: 0,
            title: item.title,
            duration: duration(for: mediaId),
            playURL: url
        )]
    }

    /// Streaming URL for a built-in video. All links verified 200.
    static func playURL(for mediaId: String) -> URL? {
        switch mediaId {
        case "pd-big-buck-bunny":
            return URL(string: "https://archive.org/download/BigBuckBunny/big_buck_bunny_720p_h264.mov")
        case "pd-sintel":
            return URL(string: "https://archive.org/download/Sintel/sintel-2048-stereo_512kb.mp4")
        case "pd-tears-of-steel":
            return URL(string: "https://archive.org/download/satplus-tears-of-steel/tears_of_steel_1080p.mp4")
        case "pd-elephants-dream":
            return URL(string: "https://archive.org/download/ElephantsDream/ed_1024_512kb.mp4")
        case "pd-night-of-the-living-dead":
            return URL(string: "https://archive.org/download/night-of-the-living-dead-1968/Night%20of%20the%20Living%20Dead%20%281968%29.mp4")
        case "pd-the-general":
            return URL(string: "https://archive.org/download/TheGeneral/The_General_512kb.mp4")
        case "pd-nosferatu":
            return URL(string: "https://archive.org/download/nosferatu.-1922/Nosferatu.1922.ia.mp4")
        case "pd-metropolis":
            return URL(string: "https://archive.org/download/metropolis-lang/Metropolis%20%281927%29%20GBR%20Eureka%20Bluray.mp4")
        case "pd-a-trip-to-the-moon":
            return URL(string: "https://archive.org/download/a-rip-to-te-o-wth-tinting/a%20rip%20to%20te%20o%20wth%20tinting.mp4")
        default:
            return nil
        }
    }

    /// Approximate runtime in seconds, for progress bars and sorting.
    static func duration(for mediaId: String) -> TimeInterval? {
        switch mediaId {
        case "pd-big-buck-bunny": return 634
        case "pd-sintel": return 888
        case "pd-tears-of-steel": return 734
        case "pd-elephants-dream": return 653
        case "pd-night-of-the-living-dead": return 5760
        case "pd-the-general": return 4500
        case "pd-nosferatu": return 5640
        case "pd-metropolis": return 9180
        case "pd-a-trip-to-the-moon": return 780
        default: return nil
        }
    }

    /// Items for the home hero banner, in display order.
    static var featured: [MediaItem] {
        ["pd-sintel", "pd-metropolis", "pd-night-of-the-living-dead"]
            .compactMap { id in videos.first { $0.id == id } }
    }

    /// Local search over the built-in library (title / author / tags).
    static func search(_ query: String) -> [MediaItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return videos.filter { item in
            item.title.lowercased().contains(needle)
                || (item.author?.lowercased().contains(needle) ?? false)
                || item.tags.contains { $0.lowercased().contains(needle) }
        }
    }

    // MARK: - Books

    /// Public-domain novels, plain text via the GITenberg mirror of
    /// Project Gutenberg (same texts; see the header comment for why
    /// the canonical gutenberg.org links are not used directly).
    static let books: [PublicDomainBook] = [
        PublicDomainBook(
            title: "Pride and Prejudice",
            author: "Jane Austen",
            year: 1813,
            gutenbergId: 1342,
            textURL: URL(string: "https://raw.githubusercontent.com/GITenberg/Pride-and-Prejudice_1342/master/1342-0.txt")!,
            blurb: "简·奥斯汀的代表作：伊丽莎白与达西先生从偏见到相爱的故事。"
        ),
        PublicDomainBook(
            title: "The Adventures of Sherlock Holmes",
            author: "Arthur Conan Doyle",
            year: 1892,
            gutenbergId: 1661,
            textURL: URL(string: "https://raw.githubusercontent.com/GITenberg/The-Adventures-of-Sherlock-Holmes_1661/master/1661-8.txt")!,
            blurb: "福尔摩斯短篇集：红发会、波西米亚丑闻、斑点带子案等十二个经典案件。"
        ),
        PublicDomainBook(
            title: "Moby-Dick",
            author: "Herman Melville",
            year: 1851,
            gutenbergId: 2701,
            textURL: URL(string: "https://raw.githubusercontent.com/GITenberg/Moby-Dick--Or-The-Whale_2701/master/2701-0.txt")!,
            blurb: "亚哈船长追捕白鲸莫比·迪克的海上史诗，美国文学的奠基之作。"
        ),
        PublicDomainBook(
            title: "Alice's Adventures in Wonderland",
            author: "Lewis Carroll",
            year: 1865,
            gutenbergId: 11,
            textURL: URL(string: "https://raw.githubusercontent.com/GITenberg/Alice-s-Adventures-in-Wonderland_11/master/11-0.txt")!,
            blurb: "爱丽丝掉进兔子洞后的奇幻历险：柴郡猫、疯帽子、红心王后。"
        ),
    ]

    // MARK: - Helpers

    private static func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar(identifier: .gregorian).date(from: components) ?? Date(timeIntervalSince1970: 0)
    }
}
