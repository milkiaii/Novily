import Foundation
import SwiftData
import SwiftUI

@Model
final class Novel {
    @Attribute(.unique) var url: String
    var title: String
    var synopsis: String
    var author: String
    var coverURL: String
    @Attribute(.externalStorage) var coverData: Data?
    var addedAt: Date
    var lastReadChapterURL: String?
    var lastReadAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Chapter.novel)
    var chapters: [Chapter] = []

    init(url: String,
         title: String,
         synopsis: String = "",
         author: String = "",
         coverURL: String = "",
         coverData: Data? = nil) {
        self.url = url
        self.title = title
        self.synopsis = synopsis
        self.author = author
        self.coverURL = coverURL
        self.coverData = coverData
        self.addedAt = Date()
    }

    var sortedChapters: [Chapter] {
        chapters.sorted { $0.index < $1.index }
    }

    var downloadedCount: Int {
        chapters.filter { $0.content != nil }.count
    }

    /// The chapter you opened last, if any.
    var lastReadChapter: Chapter? {
        guard let url = lastReadChapterURL else { return nil }
        return chapters.first { $0.url == url }
    }

    /// How far through the novel the last opened chapter is, 0...1.
    var readFraction: Double {
        guard !chapters.isEmpty, let chapter = lastReadChapter else { return 0 }
        return min(Double(chapter.index + 1) / Double(chapters.count), 1)
    }
}

@Model
final class Chapter {
    var url: String
    var title: String
    var index: Int
    var content: String?
    var isRead: Bool = false
    var novel: Novel?

    init(url: String, title: String, index: Int) {
        self.url = url
        self.title = title
        self.index = index
    }

    var isDownloaded: Bool { content != nil }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
