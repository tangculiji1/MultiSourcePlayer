// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import Foundation

// MARK: - TVBox source kinds

/// The flavour of a TVBox-compatible source (idj1-compatible set).
/// `python` is model-only: the app stores the kind so a source list
/// can describe it, but executing Python sources is out of scope and
/// is never attempted.
enum TVBoxSourceKind: String, Codable, CaseIterable {
    case cms
    case t4
    case js
    case python

    var displayName: String {
        switch self {
        case .cms: return "CMS"
        case .t4: return "T4"
        case .js: return "JS"
        case .python: return "Python（仅记录，不执行）"
        }
    }
}

// MARK: - TVBox config

/// One user-added TVBox-compatible source. The app ships no configs:
/// `TVBoxManager` starts empty and the user adds their own.
struct TVBoxConfig: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var kind: TVBoxSourceKind
    var apiURL: URL
    var isEnabled: Bool
    var lastLatencyMs: Double?
    var lastTestedAt: Date?
    /// `ext` field from a TVBox config `sites` entry, kept verbatim so a
    /// site that needs extra parameters still round-trips. Optional, so
    /// configs saved before this field existed still decode.
    var ext: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        kind: TVBoxSourceKind,
        apiURL: URL,
        isEnabled: Bool = true,
        lastLatencyMs: Double? = nil,
        lastTestedAt: Date? = nil,
        ext: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.apiURL = apiURL
        self.isEnabled = isEnabled
        self.lastLatencyMs = lastLatencyMs
        self.lastTestedAt = lastTestedAt
        self.ext = ext
    }
}
