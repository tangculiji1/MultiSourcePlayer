// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI

/// MultiSourcePlayer — a generic, free and open-source iOS aggregator
/// player framework (SwiftUI, iOS 17+).
///
/// The app ships with one built-in content source: a public-domain
/// library (Blender open movies and classic films from the Internet
/// Archive, plus public-domain novels). It bundles no other source:
/// real sources are added by the user as plugins, and every plugin
/// must respect copyright and the terms of the sites it touches.
@main
struct MultiSourcePlayerApp: App {
    @StateObject private var pluginManager = PluginManager()
    @StateObject private var mediaStore = MediaStore()
    @StateObject private var cacheManager = CacheManager.shared
    @StateObject private var tvBoxManager = TVBoxManager()
    @StateObject private var sourceManager = SourceManager()
    @StateObject private var downloadManager = DownloadManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pluginManager)
                .environmentObject(mediaStore)
                .environmentObject(cacheManager)
                .environmentObject(tvBoxManager)
                .environmentObject(sourceManager)
                .environmentObject(downloadManager)
        }
    }
}
