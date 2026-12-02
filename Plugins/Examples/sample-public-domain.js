/**
 * Sample plugin — placeholder manga ONLY.
 * SPDX-License-Identifier: GPL-3.0-only
 *
 * This is the only plugin bundled with MultiSourcePlayer, and it ships
 * NO video content at all. It returns one placeholder manga (picsum.photos,
 * a free placeholder image service) so the manga reader UI can be tried
 * without any real content. It contacts no third-party content site,
 * scrapes nothing, and contains no copyrighted material.
 *
 * Previously this file also returned Blender Foundation open movies
 * (Big Buck Bunny, Sintel, Tears of Steel) as demo videos; those were
 * removed on 2026-12-02 because the app no longer bundles any demo
 * video. Real video comes only from plugins and sources the user adds.
 *
 * Use it as a template for your own plugin: copy this file, change the
 * manifest id/name, and implement the same functions against a source
 * you have the right to use. Plugins must respect copyright and each
 * site's terms of use.
 */

const MANGA = [
  {
    id: "placeholder-manga",
    kind: "manga",
    title: "Placeholder Manga (demo)",
    author: "Sample plugin",
    coverUrl: "https://picsum.photos/seed/manga-cover/300/420",
    description: "Demo manga with placeholder pages, so the reader UI can be tried without any real content.",
    tags: ["demo"],
    chapterCount: 2,
  },
];

function allItems() {
  return [...MANGA];
}

async function categories() {
  return [{ id: "demo", name: "演示", kind: "manga" }];
}

async function search(query) {
  const q = String(query || "").toLowerCase();
  if (!q) return [];
  return allItems().filter((item) =>
    item.title.toLowerCase().includes(q) ||
    (item.author || "").toLowerCase().includes(q) ||
    (item.tags || []).some((t) => t.toLowerCase().includes(q))
  );
}

async function list(category, page) {
  void category;
  void page;
  return allItems();
}

async function detail(id) {
  const item = allItems().find((i) => i.id === id);
  if (!item) throw new Error("Unknown id: " + id);
  return item;
}

async function episodes(id) {
  // This plugin has no video content, so it has no episodes.
  void id;
  return [];
}

async function chapters(id) {
  if (id !== "placeholder-manga") return [];
  return [
    { id: "placeholder-manga-0", mediaId: id, index: 0, title: "第 1 话", pageCount: 5 },
    { id: "placeholder-manga-1", mediaId: id, index: 1, title: "第 2 话", pageCount: 5 },
  ];
}

async function playUrl(episodeId) {
  // No video content in this plugin.
  throw new Error("Unknown episode: " + episodeId);
}

async function pages(chapterId) {
  const match = /^placeholder-manga-(\d+)$/.exec(chapterId);
  if (!match) throw new Error("Unknown chapter: " + chapterId);
  const chapter = Number(match[1]);
  const out = [];
  for (let i = 0; i < 5; i++) {
    out.push({
      id: chapterId + "-p" + i,
      chapterId,
      index: i,
      imageUrl: "https://picsum.photos/seed/manga-" + chapter + "-" + i + "/800/1200",
    });
  }
  return out;
}
