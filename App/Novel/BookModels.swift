// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Compression
import Foundation

// MARK: - Local novel library models
//
// Books are local files the user imports (TXT / EPUB). The app ships
// no books and no book-source rules: `BookSourceRule` uses
// Legado-compatible field names so users can add their own rules,
// but no rule is bundled and no rule is fetched by the app.

// MARK: - Book

struct Book: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var author: String?
    var fileURL: URL
    var lastChapterIndex: Int
    var lastPosition: Double
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        title: String,
        author: String? = nil,
        fileURL: URL,
        lastChapterIndex: Int = 0,
        lastPosition: Double = 0,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.fileURL = fileURL
        self.lastChapterIndex = lastChapterIndex
        self.lastPosition = lastPosition
        self.updatedAt = updatedAt
    }
}

struct BookChapter: Codable, Hashable, Identifiable {
    var id: String
    var bookId: String
    var index: Int
    var title: String
    var content: String

    init(id: String = UUID().uuidString, bookId: String, index: Int, title: String, content: String) {
        self.id = id
        self.bookId = bookId
        self.index = index
        self.title = title
        self.content = content
    }
}

/// A user-supplied book-source rule (Legado-compatible field names).
/// No rules are bundled with the app; users add their own.
struct BookSourceRule: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var bookSourceUrl: String
    var searchUrl: String?
    var ruleBookName: String?
    var ruleBookAuthor: String?
    var ruleChapterList: String?
    var ruleChapterContent: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        bookSourceUrl: String,
        searchUrl: String? = nil,
        ruleBookName: String? = nil,
        ruleBookAuthor: String? = nil,
        ruleChapterList: String? = nil,
        ruleChapterContent: String? = nil
    ) {
        self.id = id
        self.name = name
        self.bookSourceUrl = bookSourceUrl
        self.searchUrl = searchUrl
        self.ruleBookName = ruleBookName
        self.ruleBookAuthor = ruleBookAuthor
        self.ruleChapterList = ruleChapterList
        self.ruleChapterContent = ruleChapterContent
    }
}

// MARK: - TXT chapter splitting

enum BookImporter {
    /// Split plain text into chapters on headings matching
    /// `第[0-9一二三四五六七八九十百千]+[章回节卷]` or `Chapter \d+`.
    /// Text before the first heading becomes chapter 0 ("序章" when
    /// non-empty). When no heading matches at all, the text is chunked
    /// into ~3000-character pieces instead.
    static func splitIntoChapters(text: String, bookId: String) -> [BookChapter] {
        let pattern = #"(第[0-9一二三四五六七八九十百千]+[章回节卷][^\n]{0,40}|Chapter\s+\d+[^\n]{0,40})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return chunk(text: text, bookId: bookId)
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return chunk(text: text, bookId: bookId)
        }

        var chapters: [BookChapter] = []
        // Leading text before the first heading.
        let firstRange = matches[0].range
        if firstRange.location > 0 {
            let lead = nsText.substring(to: firstRange.location)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !lead.isEmpty {
                chapters.append(BookChapter(bookId: bookId, index: 0, title: "序章", content: lead))
            }
        }
        for (offset, match) in matches.enumerated() {
            let start = match.range.location
            let end = offset + 1 < matches.count ? matches[offset + 1].range.location : nsText.length
            let title = nsText.substring(with: match.range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var content = nsText.substring(with: NSRange(location: start, length: end - start))
            // Drop the heading line itself from the body.
            if let newline = content.firstIndex(of: "\n") {
                content = String(content[content.index(after: newline)...])
            } else {
                content = ""
            }
            chapters.append(BookChapter(
                bookId: bookId,
                index: chapters.count,
                title: title.isEmpty ? "第 \(chapters.count + 1) 章" : title,
                content: content.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        return chapters.isEmpty ? chunk(text: text, bookId: bookId) : chapters
    }

    private static func chunk(text: String, bookId: String) -> [BookChapter] {
        guard !text.isEmpty else { return [] }
        var chapters: [BookChapter] = []
        var index = 0
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: 3000, limitedBy: text.endIndex) ?? text.endIndex
            chapters.append(BookChapter(
                bookId: bookId,
                index: index,
                title: "第 \(index + 1) 部分",
                content: String(text[start..<end])
            ))
            index += 1
            start = end
        }
        return chapters
    }
}

// MARK: - Minimal EPUB metadata reader

/// Reads an EPUB's title/author from its OPF metadata by parsing the
/// ZIP local file headers directly (stored + deflate entries).
/// Deflate support is best-effort (via the Compression framework);
/// on any failure — unreadable ZIP, missing container/OPF, malformed
/// XML — this returns `(nil, nil)` and the caller falls back to the
/// file name. No EPUB content is extracted beyond the metadata files.
enum EPUBMetadataReader {
    static func readMetadata(epubURL: URL) -> (title: String?, author: String?) {
        guard let data = try? Data(contentsOf: epubURL),
              let entries = ZIPReader.entries(in: data),
              let containerData = entries["META-INF/container.xml"],
              let container = String(data: containerData, encoding: .utf8),
              let opfPath = OPFPathParser.rootfilePath(in: container),
              let opfData = entries[opfPath],
              let opf = String(data: opfData, encoding: .utf8) else {
            return (nil, nil)
        }
        return OPFMetadataParser.parse(opf)
    }
}

// MARK: - ZIP local-file-header reader (stored + deflate)

private enum ZIPReader {
    /// Map of entry path -> uncompressed data, from local file headers.
    /// Stops at the first malformed header; entries parsed so far are kept.
    static func entries(in data: Data) -> [String: Data]? {
        var result: [String: Data] = [:]
        var offset = 0
        while offset + 30 <= data.count {
            let signature = data[offset..<offset + 4]
            guard signature.elementsEqual([0x50, 0x4B, 0x03, 0x04]) else { break }
            func u16(at i: Int) -> Int {
                Int(data[offset + i]) | (Int(data[offset + i + 1]) << 8)
            }
            func u32(at i: Int) -> Int {
                Int(data[offset + i]) | (Int(data[offset + i + 1]) << 8)
                    | (Int(data[offset + i + 2]) << 16) | (Int(data[offset + i + 3]) << 24)
            }
            let method = u16(at: 8)
            let compressedSize = u32(at: 18)
            let uncompressedSize = u32(at: 22)
            let nameLength = u16(at: 26)
            let extraLength = u16(at: 28)
            let nameStart = offset + 30
            let dataStart = nameStart + nameLength + extraLength
            guard dataStart + compressedSize <= data.count,
                  let name = String(data: data[nameStart..<nameStart + nameLength], encoding: .utf8) else {
                break
            }
            let compressed = data[dataStart..<dataStart + compressedSize]
            switch method {
            case 0: // stored
                result[name] = Data(compressed)
            case 8: // deflate
                if let decoded = Deflate.decode(compressed, expectedSize: uncompressedSize) {
                    result[name] = decoded
                }
            default:
                break // unsupported method: skip the entry
            }
            offset = dataStart + compressedSize
        }
        return result.isEmpty ? nil : result
    }
}

private enum Deflate {
    /// Best-effort raw-deflate decode via the Compression framework
    /// (COMPRESSION_ZLIB handles the zlib wrapper EPUB entries use).
    /// Returns nil when decoding fails or the size does not match.
    static func decode(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize < 256 * 1024 * 1024 else { return nil }
        return data.withUnsafeBytes { source in
            guard let sourcePtr = source.baseAddress else { return nil as Data? }
            var output = Data(count: expectedSize)
            let decoded = output.withUnsafeMutableBytes { destination in
                compression_decode_buffer(
                    destination.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    expectedSize,
                    sourcePtr.assumingMemoryBound(to: UInt8.self),
                    data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
            guard decoded == expectedSize else { return nil }
            return output
        }
    }
}

// MARK: - container.xml / OPF parsing

private enum OPFPathParser {
    /// Extract the `full-path` of the first `<rootfile>` in container.xml.
    static func rootfilePath(in xml: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"full-path\s*=\s*"([^"]+)""#),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: xml) else {
            return nil
        }
        return String(xml[range])
    }
}

private final class OPFMetadataParser: NSObject, XMLParserDelegate {
    private var title: String?
    private var author: String?
    private var currentElement: String?
    private var currentText = ""

    static func parse(_ xml: String) -> (title: String?, author: String?) {
        guard let data = xml.data(using: .utf8) else { return (nil, nil) }
        let parser = OPFMetadataParser()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        _ = xmlParser.parse()
        return (parser.title, parser.author)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = qName ?? elementName
        if name.hasSuffix("title") || name.hasSuffix("creator") {
            currentElement = name
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentElement != nil else { return }
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard let currentElement else { return }
        let name = qName ?? elementName
        guard name == currentElement else { return }
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentElement.hasSuffix("title"), title == nil, !text.isEmpty {
            title = text
        } else if currentElement.hasSuffix("creator"), author == nil, !text.isEmpty {
            author = text
        }
        self.currentElement = nil
    }
}

// MARK: - EPUB plain-text extraction (best-effort)

/// Extracts readable text from an EPUB for the local reader: takes
/// the .xhtml/.html entries (sorted by path, which usually follows
/// reading order), strips tags, and joins them. Best-effort only —
/// complex EPUBs (nonlinear spine, heavy CSS) may come out in the
/// wrong order or with stray text. Returns nil when nothing usable
/// is found.
enum EPUBTextExtractor {
    static func extractText(epubURL: URL) -> String? {
        guard let data = try? Data(contentsOf: epubURL),
              let entries = ZIPReader.entries(in: data) else {
            return nil
        }
        let htmlPaths = entries.keys
            .filter { $0.lowercased().hasSuffix(".xhtml") || $0.lowercased().hasSuffix(".html") || $0.lowercased().hasSuffix(".htm") }
            .sorted()
        var parts: [String] = []
        for path in htmlPaths {
            guard let htmlData = entries[path],
                  let html = String(data: htmlData, encoding: .utf8) else { continue }
            let text = stripTags(html)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
        }
        let joined = parts.joined(separator: "\n\n")
        return joined.isEmpty ? nil : joined
    }

    private static func stripTags(_ html: String) -> String {
        var text = html
        // Drop script/style blocks first.
        for pattern in [#"<script[^>]*>.*?</script>"#, #"<style[^>]*>.*?</style>"#] {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) {
                text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
            }
        }
        // Paragraph / heading / line breaks become newlines.
        for pattern in [#"</(p|h[1-6]|div|li|tr)>"#, #"<br\s*/?>"#] {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\n")
            }
        }
        if let regex = try? NSRegularExpression(pattern: "<[^>]+>") {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        // Decode the common entities; anything else is left as-is.
        for (entity, replacement) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text
    }
}
