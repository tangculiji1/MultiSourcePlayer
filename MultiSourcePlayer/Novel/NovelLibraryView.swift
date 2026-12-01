// SPDX-License-Identifier: GPL-3.0-only
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Novel library (the 小说 tab)
//
// Local books only: the user imports TXT / EPUB files. Books are
// persisted as JSON in Application Support/Books/books.json, with
// each book's source file and chapters under
// Application Support/Books/<book-id>/. Book text is local by
// definition — reading works fully offline.

struct NovelLibraryView: View {
    @State private var books: [Book] = []
    @State private var showingTXTImporter = false
    @State private var showingEPUBImporter = false
    @State private var importError: String?
    @State private var readingBook: Book?
    @State private var readingChapters: [BookChapter] = []

    var body: some View {
        NavigationStack {
            List {
                if books.isEmpty {
                    Text("还没有本地小说\n导入 TXT 或 EPUB 文件后可离线阅读。")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
                ForEach(books) { book in
                    Button {
                        readingChapters = loadChapters(for: book)
                        readingBook = book
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(book.title).font(.headline).lineLimit(2)
                                if let author = book.author {
                                    Text(author).font(.subheadline).foregroundStyle(.secondary)
                                }
                                if book.lastChapterIndex > 0 || book.lastPosition > 0 {
                                    Text("读到第 \(book.lastChapterIndex + 1) 章")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                    }
                }
                .onDelete(perform: deleteBooks)
            }
            .navigationTitle("小说")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("导入") {
                        Button("导入 TXT") { showingTXTImporter = true }
                        Button("导入 EPUB") { showingEPUBImporter = true }
                    }
                }
            }
            .fileImporter(isPresented: $showingTXTImporter, allowedContentTypes: [.plainText], allowsMultipleSelection: false) { result in
                importResult(result, kind: .txt)
            }
            .fileImporter(isPresented: $showingEPUBImporter, allowedContentTypes: [UTType(filenameExtension: "epub") ?? .data], allowsMultipleSelection: false) { result in
                importResult(result, kind: .epub)
            }
            .alert("导入失败", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好") { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .fullScreenCover(item: $readingBook) { book in
                NovelReaderView(book: book, chapters: readingChapters) { chapterIndex, position in
                    saveProgress(for: book, chapterIndex: chapterIndex, position: position)
                }
            }
            .onAppear { loadBooks() }
        }
    }

    // MARK: - Storage

    private enum ImportKind { case txt, epub }

    private static func booksDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Books", isDirectory: true)
    }

    private static func booksIndexURL() -> URL {
        booksDirectory().appendingPathComponent("books.json")
    }

    private func loadBooks() {
        let url = Self.booksIndexURL()
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([Book].self, from: data) else {
            books = []
            return
        }
        books = saved.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func saveBooks() {
        let dir = Self.booksDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(books) else { return }
        try? data.write(to: Self.booksIndexURL(), options: [.atomic])
    }

    private func chaptersURL(for book: Book) -> URL {
        Self.booksDirectory()
            .appendingPathComponent(book.id, isDirectory: true)
            .appendingPathComponent("chapters.json")
    }

    private func loadChapters(for book: Book) -> [BookChapter] {
        guard let data = try? Data(contentsOf: chaptersURL(for: book)),
              let chapters = try? JSONDecoder().decode([BookChapter].self, from: data) else {
            return []
        }
        return chapters.sorted { $0.index < $1.index }
    }

    private func saveChapters(_ chapters: [BookChapter], for book: Book) {
        let dir = Self.booksDirectory().appendingPathComponent(book.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(chapters) else { return }
        try? data.write(to: chaptersURL(for: book), options: [.atomic])
    }

    private func saveProgress(for book: Book, chapterIndex: Int, position: Double) {
        guard let index = books.firstIndex(where: { $0.id == book.id }) else { return }
        books[index].lastChapterIndex = chapterIndex
        books[index].lastPosition = position
        books[index].updatedAt = Date()
        saveBooks()
    }

    private func deleteBooks(at offsets: IndexSet) {
        for index in offsets {
            let book = books[index]
            let dir = Self.booksDirectory().appendingPathComponent(book.id, isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
        }
        books.remove(atOffsets: offsets)
        saveBooks()
    }

    // MARK: - Import

    private func importResult(_ result: Result<[URL], Error>, kind: ImportKind) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            importFile(url, kind: kind)
        }
    }

    private func importFile(_ url: URL, kind: ImportKind) {
        guard url.startAccessingSecurityScopedResource() else {
            importError = "无法访问该文件。"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        let bookId = UUID().uuidString
        let dir = Self.booksDirectory().appendingPathComponent(bookId, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let storedURL = dir.appendingPathComponent("source.\(kind == .epub ? "epub" : "txt")")
            if FileManager.default.fileExists(atPath: storedURL.path) {
                try FileManager.default.removeItem(at: storedURL)
            }
            try FileManager.default.copyItem(at: url, to: storedURL)

            let title: String
            let author: String?
            let text: String
            switch kind {
            case .txt:
                text = (try? String(contentsOf: url, encoding: .utf8))
                    ?? (try? String(contentsOf: url, encoding: .gbk)) ?? ""
                title = url.deletingPathExtension().lastPathComponent
                author = nil
            case .epub:
                let metadata = EPUBMetadataReader.readMetadata(epubURL: url)
                title = metadata.title ?? url.deletingPathExtension().lastPathComponent
                author = metadata.author
                text = EPUBTextExtractor.extractText(epubURL: url) ?? ""
            }
            guard !text.isEmpty else {
                try? FileManager.default.removeItem(at: dir)
                importError = "未能从该文件中读取到正文。"
                return
            }
            let chapters = BookImporter.splitIntoChapters(text: text, bookId: bookId)
            let book = Book(id: bookId, title: title, author: author, fileURL: storedURL)
            saveChapters(chapters, for: book)
            books.insert(book, at: 0)
            saveBooks()
        } catch {
            try? FileManager.default.removeItem(at: dir)
            importError = error.localizedDescription
        }
    }
}

// MARK: - String.Encoding GBK fallback

private extension String.Encoding {
    /// GBK (used by many Chinese TXT novels). Falls back gracefully:
    /// if the encoding is unavailable the decode returns nil.
    static let gbk = String.Encoding(rawValue: 0x80000632) // kCFStringEncodingGB_18030_2000
}

// MARK: - Novel detail placeholder (required by SearchView)

/// Search results of kind `.novel` land here: novels are read from
/// locally imported files, so there is no online novel detail page.
/// Shows the title and points at the local library.
struct NovelDetailPlaceholderView: View {
    var item: MediaItem

    @State private var showingLibraryNote = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "book")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(item.title)
                .font(.title2)
                .bold()
                .multilineTextAlignment(.center)
            Text("小说详情需通过本地导入阅读")
                .foregroundStyle(.secondary)
            Text("本应用不提供在线小说源。请在「小说」标签页导入 TXT 或 EPUB 文件后离线阅读。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("打开小说书架说明") { showingLibraryNote = true }
                .buttonStyle(.bordered)
        }
        .padding()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("本地小说", isPresented: $showingLibraryNote) {
            Button("好") {}
        } message: {
            Text("在「小说」标签页点右上角「导入」，选择 TXT 或 EPUB 文件即可加入书架，支持离线阅读与听书。")
        }
    }
}
