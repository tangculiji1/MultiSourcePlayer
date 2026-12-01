/**
 * MultiSourcePlayer plugin API — TypeScript definitions.
 * SPDX-License-Identifier: GPL-3.0-only
 * Fix 2026-12-01: sample resource paths in project.pbxproj corrected to ../../Plugins/.
 *
 * A plugin is a single JavaScript file (plus a manifest JSON) that
 * implements the functions below. It runs inside a sandboxed JS engine:
 * vendored QuickJS by default (see README), JavaScriptCore as a
 * fallback that also provides the host fetch() bridge.
 *
 * SANDBOX RULES — what a plugin can and cannot do:
 *  - CAN call the functions declared below (`search`, `categories`,
 *    `list`, `detail`, `episodes`, `chapters`, `playUrl`, `pages`).
 *  - CAN use the host-provided `fetch(url)` bridge (https only) to
 *    request data. The host may restrict hosts, cap sizes, and log calls.
 *  - CANNOT access the file system, `require`/`import` host files, or
 *    open sockets, WebSockets or XMLHttpRequest directly.
 *  - CANNOT run forever: each call is limited to 10 seconds, and the
 *    runtime is discarded after a timeout.
 *  - CANNOT see other plugins, the user's files, or any host objects.
 *
 * LEGAL RULES — plugins must respect copyright and the terms of every
 * site they touch. Do not write plugins that scrape copyrighted
 * short dramas, videos or manga from sites that forbid it, and do not
 * distribute plugins that do. The app ships with no real content
 * sources; the bundled sample plugin returns public-domain demo items
 * only.
 */

/** One media title. Field names match the Swift `MediaItem` model. */
export interface MediaItem {
  /** Stable id within this plugin. */
  id: string;
  /** "short_drama" | "video" | "manga". */
  kind: "short_drama" | "video" | "manga";
  title: string;
  author?: string;
  /** Cover image URL (https). */
  coverUrl?: string;
  description?: string;
  tags?: string[];
  rating?: number;
  episodeCount?: number;
  chapterCount?: number;
}

export interface SourceCategory {
  id: string;
  name: string;
  kind: "short_drama" | "video" | "manga";
}

export interface Episode {
  id: string;
  mediaId: string;
  /** 0-based episode number. */
  index: number;
  title: string;
  /** Duration in seconds, if known. */
  duration?: number;
  /** Direct play URL is filled in by `playUrl()`; may be omitted here. */
  playUrl?: string;
  thumbnailUrl?: string;
}

export interface Chapter {
  id: string;
  mediaId: string;
  /** 0-based chapter number. */
  index: number;
  title: string;
  pageCount?: number;
}

export interface MangaPage {
  id: string;
  chapterId: string;
  /** 0-based page number. */
  index: number;
  imageUrl: string;
}

/** Categories this plugin offers. Return [] if it has none. */
export declare function categories(): Promise<SourceCategory[]>;

/** Search across this plugin's catalogue. */
export declare function search(query: string): Promise<MediaItem[]>;

/** List items in a category, one page at a time (page starts at 1). */
export declare function list(category: string, page: number): Promise<MediaItem[]>;

/** Full details for one item. */
export declare function detail(id: string): Promise<MediaItem>;

/** Episodes of a short drama / video. */
export declare function episodes(id: string): Promise<Episode[]>;

/** Chapters of a manga. */
export declare function chapters(id: string): Promise<Chapter[]>;

/** Resolve the playable URL for one episode. */
export declare function playUrl(episodeId: string): Promise<{ url: string }>;

/** Pages of one manga chapter, in reading order. */
export declare function pages(chapterId: string): Promise<MangaPage[]>;

/**
 * Host-provided network bridge. The ONLY network access a plugin has.
 * `fetch` returns the response body as text. Only https URLs are
 * allowed; the host may enforce an allow-list and a size cap.
 *
 * NOTE — QuickJS runtime: the vendored QuickJS engine gives JS no
 * network at all, so `fetch()` is NOT defined there. Instead a plugin
 * that needs the network returns `{ "fetchUrl": "https://…" }` from a
 * request function, and the host fetches it and calls the matching
 * `parse*` function with the text, e.g. `parseSearch({ text })`.
 * See `PluginManager.fetchable` in the Swift code. The direct `fetch()`
 * bridge below is available in the JavaScriptCore fallback runtime.
 */
export declare function fetch(url: string): Promise<string>;
