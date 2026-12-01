// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - Pinyin search

/// Pinyin-aware matching for Chinese titles, so "san ti" finds
/// 《三体》 and "st" matches its initials.
///
/// Built on `StringTransform` (`.mandarinToLatin` + `.stripDiacritics`),
/// lower-cased with spaces removed. No bundled dictionary: the system
/// transform handles the conversion.
enum PinyinSearch {
    /// Full pinyin of a string, lower-cased with no spaces or tones.
    /// e.g. "三体" -> "santi", "Hello World" -> "helloworld".
    static func pinyin(of string: String) -> String {
        let latin = string.applyingTransform(.mandarinToLatin, reverse: false) ?? string
        let stripped = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return stripped.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    /// First letter of each pinyin syllable, e.g. "三体" -> "st".
    static func initials(of string: String) -> String {
        let latin = string.applyingTransform(.mandarinToLatin, reverse: false) ?? string
        let stripped = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return stripped.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .compactMap { $0.first.map(String.init) }
            .joined()
    }

    /// True when any of these hold:
    ///  - title contains the query (case-insensitive);
    ///  - pinyin(title) contains pinyin(query);
    ///  - initials(title) starts with initials(query);
    ///  - the query is a fuzzy ordered-character (subsequence) match
    ///    in the title or its pinyin.
    static func matches(query: String, title: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return false }
        let t = title.lowercased()
        if t.contains(q) { return true }
        let queryPinyin = pinyin(of: q)
        if !queryPinyin.isEmpty && pinyin(of: title).contains(queryPinyin) { return true }
        let queryInitials = initials(of: q)
        if !queryInitials.isEmpty && initials(of: title).hasPrefix(queryInitials) { return true }
        if isSubsequence(q, in: t) { return true }
        if !queryPinyin.isEmpty && isSubsequence(queryPinyin, in: pinyin(of: title)) { return true }
        return false
    }

    /// Relevance score: exact title = 1.0, title prefix = 0.9,
    /// pinyin contains = 0.8, initials match = 0.7, fuzzy match = 0.5,
    /// no match = 0.
    static func score(query: String, title: String) -> Double {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return 0 }
        let t = title.lowercased()
        if t == q { return 1.0 }
        if t.hasPrefix(q) { return 0.9 }
        let queryPinyin = pinyin(of: q)
        if !queryPinyin.isEmpty && pinyin(of: title).contains(queryPinyin) { return 0.8 }
        let queryInitials = initials(of: q)
        if !queryInitials.isEmpty && initials(of: title).hasPrefix(queryInitials) { return 0.7 }
        if isSubsequence(q, in: t) { return 0.5 }
        if !queryPinyin.isEmpty && isSubsequence(queryPinyin, in: pinyin(of: title)) { return 0.5 }
        return 0
    }

    // MARK: - Helpers

    /// True when every character of `needle` appears in `haystack`
    /// in order (not necessarily adjacent).
    private static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        guard !needle.isEmpty else { return false }
        var needleIndex = needle.startIndex
        for char in haystack {
            if char == needle[needleIndex] {
                needleIndex = needle.index(after: needleIndex)
                if needleIndex == needle.endIndex { return true }
            }
        }
        return false
    }
}
