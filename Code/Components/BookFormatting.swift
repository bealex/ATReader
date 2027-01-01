//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import Foundation
import SwiftUI

/// Shared number and date wording, so every screen phrases a book's size the same way.
enum BookFormatting {
    static func likes(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }

        return count.formatted(.number.notation(.compactName))
    }

    static func progress(_ value: Double?) -> String? {
        guard let value, value > 0 else { return nil }

        return (value).formatted(.percent.precision(.fractionLength(0)))
    }

    /// When this copy last moved, in the words that fit where it came from: the service updates a
    /// book, Litres hands one over, and a file is put on the device by the reader.
    static func moved(_ date: Date?, origin: CoverOrigin?) -> String? {
        guard let date else { return nil }

        let when = date.formatted(.relative(presentation: .named))

        return switch origin {
            case .litres: String(localized: "Downloaded \(when)")
            case .file: String(localized: "Uploaded \(when)")
            case .service, nil: String(localized: "Updated \(when)")
        }
    }

    private static let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// A book's blurb as text to read, with every web address in it a link.
    static func blurb(_ html: String) -> AttributedString {
        let plain = BookHTML.paragraphs(from: html).map(\.text).joined(separator: "\n\n")
        var blurb = AttributedString(plain)

        for found in links?.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) ?? [] {
            guard
                let url = found.url,
                url.scheme == "http" || url.scheme == "https",
                let range = Range(found.range, in: blurb)
            else { continue }

            blurb[range].link = url
        }

        return blurb
    }
}

/// What a shelf is called and what it looks like, which is the app's wording rather than the service's.
extension BookShelf {
    var title: String {
        switch self {
            case .none: String(localized: "Not in library")
            case .reading: String(localized: "Reading")
            case .saved: String(localized: "Saved")
            case .finished: String(localized: "Finished")
            case .disliked: String(localized: "Disliked")
        }
    }

    var systemImage: String {
        switch self {
            case .none: "book"
            case .reading: "book.fill"
            case .saved: "bookmark.fill"
            case .finished: "checkmark.circle.fill"
            case .disliked: "hand.thumbsdown.fill"
        }
    }
}

/// What a chapter is called in a list. A chapter the author left unnamed is called by its number, which
/// is the app's wording: the service has no say in it.
extension BookChapter {
    /// True where the book set out its own divisions, which a book off a file does and the service
    /// does not.
    ///
    /// A piece such a book gave no name to is not a chapter it made, so it is never given a number the
    /// book never gave it. The reader draws no heading over one for the same reason.
    var carriesItsOwnStructure: Bool { workId.map(BookNumbering.isLocal) ?? false }

    var displayTitle: String {
        guard
            let title,
            !title.isEmpty
        else {
            guard !carriesItsOwnStructure else { return String(localized: "Untitled") }

            return String(localized: "Chapter \((sortOrder ?? 0) + 1)")
        }

        return title
    }

    /// How deep this stands. A book that said nothing about its own structure is all one level.
    var contentsLevel: Int { max(1, level ?? 1) }
}

extension [BookChapter] {
    /// What each of these is called in a contents list.
    ///
    /// A piece the book named keeps its name. One it did not is called by what it is and which one it
    /// is: the pieces a chapter is cut into are counted within that chapter rather than through the
    /// whole book, so the first under every heading is the first.
    func contentsNames() -> [String] {
        var counted = 0

        return map { chapter in
            if let title = chapter.title, !title.isEmpty {
                counted = 0
                return title
            }

            guard
                chapter.contentsLevel > 1 || chapter.carriesItsOwnStructure
            else {
                counted = 0
                return chapter.displayTitle
            }

            counted += 1
            return String(localized: "Piece \(counted)")
        }
    }
}
