/**
 * Sample plugin — public-domain demo content ONLY.
 * SPDX-License-Identifier: GPL-3.0-only
 *
 * This is the only plugin bundled with MultiSourcePlayer. It returns
 * public-domain sample videos from the Blender Foundation open movies
 * (Big Buck Bunny, Sintel, Tears of Steel), hosted on Google's public
 * sample bucket, and placeholder manga pages (picsum.photos, a free
 * placeholder image service). It contacts no third-party content site,
 * scrapes nothing, and contains no copyrighted material.
 *
 * Use it as a template for your own plugin: copy this file, change the
 * manifest id/name, and implement the same functions against a source
 * you have the right to use. Plugins must respect copyright and each
 * site's terms of use.
 */

const VIDEOS = [
  {
    id: "big-buck-bunny",
    kind: "video",
    title: "Big Buck Bunny",
    author: "Blender Foundation",
    coverUrl: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/BigBuckBunny.jpg",
    description: "Big Buck Bunny is a short computer-animated comedy film by the Blender Institute, released under a Creative Commons license.",
    tags: ["animation", "open movie", "public sample"],
    episodeCount: 1,
  },
  {
    id: "sintel",
    kind: "video",
    title: "Sintel",
    author: "Blender Foundation",
    coverUrl: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/Sintel.jpg",
    description: "Sintel is an open fantasy film by the Blender Institute, released under a Creative Commons license.",
    tags: ["animation", "open movie", "public sample"],
    episodeCount: 1,
  },
  {
    id: "tears-of-steel",
    kind: "video",
    title: "Tears of Steel",
    author: "Blender Foundation",
    coverUrl: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/TearsOfSteel.jpg",
    description: "Tears of Steel is an open science-fiction film by the Blender Institute, released under a Creative Commons license.",
    tags: ["animation", "open movie", "public sample"],
    episodeCount: 1,
  },
];

const PLAY_URLS = {
  "big-buck-bunny-0": "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4",
  "sintel-0": "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4",
  "tears-of-steel-0": "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4",
};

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
  // The short-drama feed reuses the same open movies as vertical demo
  // episodes, so the feed is never empty on a fresh install.
  const shorts = VIDEOS.map((v) => ({
    id: v.id + "-short",
    kind: "short_drama",
    title: v.title + " (short demo)",
    author: v.author,
    coverUrl: v.coverUrl,
    description: v.description,
    tags: v.tags,
    episodeCount: 1,
  }));
  return [...shorts, ...VIDEOS, ...MANGA];
}

async function categories() {
  return [
    { id: "all", name: "全部", kind: "video" },
    { id: "animation", name: "动画", kind: "video" },
    { id: "demo", name: "演示", kind: "manga" },
  ];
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
  const items = allItems();
  if (category === "animation") return items.filter((i) => i.kind === "video");
  if (category === "demo") return items.filter((i) => i.kind === "manga");
  void page;
  return items;
}

async function detail(id) {
  const item = allItems().find((i) => i.id === id);
  if (!item) throw new Error("Unknown id: " + id);
  return item;
}

async function episodes(id) {
  const base = id.replace(/-short$/, "");
  const video = VIDEOS.find((v) => v.id === base);
  if (!video) return [];
  return [
    {
      id: base + "-0",
      mediaId: id,
      index: 0,
      title: video.title,
      duration: 596,
      thumbnailUrl: video.coverUrl,
    },
  ];
}

async function chapters(id) {
  if (id !== "placeholder-manga") return [];
  return [
    { id: "placeholder-manga-0", mediaId: id, index: 0, title: "第 1 话", pageCount: 5 },
    { id: "placeholder-manga-1", mediaId: id, index: 1, title: "第 2 话", pageCount: 5 },
  ];
}

async function playUrl(episodeId) {
  const url = PLAY_URLS[episodeId];
  if (!url) throw new Error("Unknown episode: " + episodeId);
  return { url };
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
