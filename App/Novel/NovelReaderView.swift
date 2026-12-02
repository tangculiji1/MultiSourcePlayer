// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// MultiSourcePlayer — free and open-source iOS aggregator player framework.
// Copyright (C) 2026 MultiSourcePlayer contributors.
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

import AVFoundation
import Perception
import SwiftUI

// MARK: - Novel reader
//
// Local books only: the text comes from a file the user imported, so
// reading is fully offline. Progress is reported through `onProgress`
// and persisted by the caller (NovelLibraryView).

struct NovelReaderView: View {
    var book: Book
    var chapters: [BookChapter]
    var onProgress: ((Int, Double) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var chapterIndex: Int
    @State private var pageIndex: Int = 0
    @State private var isPaging = true
    @State private var fontSize: CGFloat = 18
    @State private var theme: ReaderTheme = .white
    @State private var showingChapters = false
    @State private var isSpeaking = false

    @StateObject private var speaker = SpeechReader()

    init(book: Book, chapters: [BookChapter], onProgress: ((Int, Double) -> Void)? = nil) {
        self.book = book
        self.chapters = chapters
        self.onProgress = onProgress
        // Resume where the library says we stopped.
        self._chapterIndex = State(initialValue: min(max(book.lastChapterIndex, 0), max(chapters.count - 1, 0)))
    }

    private var chapter: BookChapter? {
        guard chapters.indices.contains(chapterIndex) else { return nil }
        return chapters[chapterIndex]
    }

    /// The current chapter split into ~600-character pages for paging mode.
    private var pages: [String] {
        guard let content = chapter?.content, !content.isEmpty else { return ["（本章无正文）"] }
        var result: [String] = []
        var start = content.startIndex
        while start < content.endIndex {
            let end = content.index(start, offsetBy: 600, limitedBy: content.endIndex) ?? content.endIndex
            result.append(String(content[start..<end]))
            start = end
        }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isPaging {
                    TabView(selection: $pageIndex) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                            ScrollView {
                                Text(page)
                                    .font(.system(size: fontSize))
                                    .foregroundStyle(theme.textColor)
                                    .lineSpacing(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding()
                            }
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                } else {
                    ScrollView {
                        Text(chapter?.content ?? "（本章无正文）")
                            .font(.system(size: fontSize))
                            .foregroundStyle(theme.textColor)
                            .lineSpacing(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                }

                controls
            }
            .background(theme.backgroundColor)
            .navigationTitle(chapter?.title ?? book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                WithPerceptionTracking {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭") { dismiss() }
                    }
                }
            }
            .toolbar {
                WithPerceptionTracking {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("目录") { showingChapters = true }
                    }
                }
            }
            .sheet(isPresented: $showingChapters) {
                chapterListSheet
            }
            .onChange(of: chapterIndex) { _, _ in
                pageIndex = 0
                reportProgress()
            }
            .onChange(of: pageIndex) { _, _ in reportProgress() }
            .onDisappear {
                speaker.stop()
                reportProgress()
            }
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                Button("上一章") { goToChapter(chapterIndex - 1) }
                    .disabled(chapterIndex <= 0)
                Spacer()
                Text("第 \(chapterIndex + 1) / \(max(chapters.count, 1)) 章")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("下一章") { goToChapter(chapterIndex + 1) }
                    .disabled(chapterIndex >= chapters.count - 1)
            }
            .buttonStyle(.bordered)

            HStack(spacing: 16) {
                Picker("模式", selection: $isPaging) {
                    Text("分页").tag(true)
                    Text("滚动").tag(false)
                }
                .pickerStyle(.segmented)

                Stepper("字号 \(Int(fontSize))", value: $fontSize, in: 14...24, step: 1)
                    .frame(maxWidth: 170)

                Picker("主题", selection: $theme) {
                    ForEach(ReaderTheme.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
            }
            .font(.subheadline)

            // Text-to-speech: speaks the current chapter, stops on disappear.
            HStack(spacing: 12) {
                Button(isSpeaking ? "暂停朗读" : "朗读本章") {
                    if isSpeaking {
                        speaker.pause()
                        isSpeaking = false
                    } else {
                        speaker.speak(chapter?.content ?? "")
                        isSpeaking = true
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("停止") {
                    speaker.stop()
                    isSpeaking = false
                }
                .buttonStyle(.bordered)
                .disabled(!isSpeaking)
                Spacer()
                Text("离线阅读 · 本地文本")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(theme.backgroundColor)
    }

    private var chapterListSheet: some View {
        NavigationStack {
            List(Array(chapters.enumerated()), id: \.element.id) { index, item in
                Button {
                    goToChapter(index)
                    showingChapters = false
                } label: {
                    HStack {
                        Text(item.title).lineLimit(1)
                        Spacer()
                        if index == chapterIndex { Image(systemName: "checkmark") }
                    }
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                WithPerceptionTracking {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { showingChapters = false }
                    }
                }
            }
        }
    }

    private func goToChapter(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        speaker.stop()
        isSpeaking = false
        chapterIndex = index
        pageIndex = 0
    }

    /// Position within the chapter: page fraction in paging mode,
    /// 0 otherwise. The caller persists (chapterIndex, position).
    private func reportProgress() {
        let position: Double
        if isPaging, !pages.isEmpty {
            position = Double(pageIndex) / Double(pages.count)
        } else {
            position = 0
        }
        onProgress?(chapterIndex, position)
    }
}

// MARK: - Reader theme

enum ReaderTheme: String, CaseIterable, Identifiable {
    case white, sepia, dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .white: return "白"
        case .sepia: return "米黄"
        case .dark: return "黑"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .white: return .white
        case .sepia: return Color(red: 0.96, green: 0.92, blue: 0.82)
        case .dark: return .black
        }
    }

    var textColor: Color {
        switch self {
        case .white: return .black
        case .sepia: return Color(red: 0.25, green: 0.2, blue: 0.15)
        case .dark: return .white
        }
    }
}

// MARK: - TTS wrapper

/// Thin wrapper around AVSpeechSynthesizer. `speak` reads the given
/// text (Chinese locale when available); `pause`/`stop` mirror the
/// reader buttons. The reader stops speech in `onDisappear`.
final class SpeechReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    // AVSpeechSynthesizer is not Sendable; the reader is only ever driven
    // from the main actor (via @StateObject), so the stored synthesizer is
    // exempted from the Swift 6 Sendable check rather than the whole class.
    nonisolated(unsafe) private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    func pause() {
        synthesizer.pauseSpeaking(at: .immediate)
    }

    func resume() {
        synthesizer.continueSpeaking()
    }

    func stop() {
        guard synthesizer.isSpeaking || synthesizer.isPaused else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }
}
