// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.

import Foundation

// MARK: - Built-in public-domain books
//
// The app's only bundled content is this small bookshelf of public-domain
// novels, served from the GITenberg mirror of Project Gutenberg. There is
// NO bundled video in the app any more: the demo videos that used to live
// here (Blender open movies and Internet Archive films) were removed on
// 2026-12-02, and the bundled sample plugin no longer returns videos
// either. Video comes only from plugins and sources the user adds.
//
// URL policy: every book URL below was verified with `curl -I`
// (HTTP 200) on 2026-12-01 before being written here. Project
// Gutenberg's own site (gutenberg.org) was down for maintenance that
// day, and the Internet Archive `_djvu.txt` copies of Pride and
// Prejudice and Moby-Dick returned 401. The books below are therefore
// fetched from GITenberg (github.com/GITenberg), which mirrors the exact
// Gutenberg texts. The canonical Gutenberg ebook numbers are kept in
// `gutenbergId` so the official links can be rebuilt at any time:
// https://www.gutenberg.org/ebooks/<gutenbergId>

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
}
