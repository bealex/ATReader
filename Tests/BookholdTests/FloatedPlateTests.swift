//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookRenderer
import BookStorage
import Foundation
import Testing
import UIKit

@testable import Bookhold

/// A plate too deep to join the page its text runs out on moves down the text: the lines after it fill
/// that page, and the plate opens the next one at the size it was set.
///
/// Every paragraph is one short line, so a page holds a known number of them and every one of them can
/// be found again by its words.
@MainActor
struct FloatedPlateTests {
    private static let workId = BookNumbering.workId(sequence: 9998)
    private static let context = JustificationTests.testContext

    /// How many lines a page of the test's own measure holds.
    private static var perPage: Int { Int(context.textSize.height / context.style.pageLine) }

    /// - Parameter share: how much of a page the text before the plate runs to past its last full one.
    ///   At a third the plate shrinks to share its page with it; past that the plate moves down the text.
    @Test(arguments: [ 0.3, 0.5, 0.75 ])
    func fillsThePageTheTextRanOutOn(share: Double) async throws {
        let before = Self.perPage + Int(Double(Self.perPage) * share)
        let book = try #require(await Self.book(linesBefore: before, after: Self.perPage * 2))
        let pages = await Self.forward(through: book)
        let plate = try #require(pages.firstIndex { $0.isPicture }, "no page carried the plate")

        for page in pages[..<plate] {
            #expect(page.shortfall < 1, "a page before the plate stands \(page.shortfall) lines short")
        }

        if share > 0.4 { #expect(pages[plate].lines.isEmpty, "the plate shared its page with \(pages[plate].lines)") }
    }

    @Test
    func setsEveryLineOnceEitherWay() async throws {
        let before = Self.perPage + Self.perPage / 2
        let after = Self.perPage * 2
        let book = try #require(await Self.book(linesBefore: before, after: after))
        let forward = await Self.forward(through: book)
        let backward = await Self.backward(through: book, from: try #require(forward.last?.page))
        let every = Set((0 ..< before + after).map(Self.words))

        for walk in [ forward, backward ] {
            let set = walk.flatMap(\.lines)

            #expect(Set(set) == every)
            #expect(set.count == every.count, "a line was set twice")
            #expect(walk.count { $0.isPicture } == 1)
        }
    }

    // MARK: - The book

    private struct Seen {
        var page: BookPage
        var lines: [String]
        var isPicture: Bool
        var shortfall: CGFloat
    }

    private static func words(_ index: Int) -> String { "Строка \(index)." }

    private static func book(linesBefore before: Int, after: Int) async -> BookLayout? {
        guard let source = picture() else { return nil }

        let paragraphs = (0 ..< before).map { "<p>\(words($0))</p>" }
            + [ "<img src=\"\(source)\">" ]
            + (before ..< before + after).map { "<p>\(words($0))</p>" }
        let content = await ChapterContent.prepare(html: paragraphs.joined())

        return BookLayout(
            chapters: [ BookLayout.Chapter(id: 1, heading: ChapterHeading(), opensItsOwnPage: true) ],
            context: context,
            content: { _ in content }
        )
    }

    private static func seen(_ page: BookPage, in book: BookLayout) -> Seen {
        guard case let .text(pieces) = page.content else { return Seen(page: page, lines: [], isPicture: false, shortfall: 0) }

        let text = pieces.map { $0.layout.pageText($0.page) }.joined(separator: "\n")
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

        return Seen(
            page: page,
            lines: lines.filter { $0.hasPrefix("Строка") },
            isPicture: pieces.contains { $0.layout.typesetLines(on: $0.page).contains(where: \.isImage) },
            shortfall: book.shortfall(of: page)
        )
    }

    private static func forward(through book: BookLayout) async -> [Seen] {
        guard var page = await book.page(at: BookPosition(chapterId: 1, offset: 0)) else { return [] }

        var pages = [ seen(page, in: book) ]

        while let next = await book.page(after: page), pages.count < 50 {
            page = next
            pages.append(seen(page, in: book))
        }

        return pages
    }

    private static func backward(through book: BookLayout, from last: BookPage) async -> [Seen] {
        var page = last
        var pages = [ seen(page, in: book) ]

        while let previous = await book.page(before: page), pages.count < 50 {
            page = previous
            pages.insert(seen(page, in: book), at: 0)
        }

        return pages
    }

    /// A plate twice as tall as it is wide, which the page sets at its whole depth.
    private static func picture() -> String? {
        let directory = LocalBookFiles.imagesDirectory(workId: workId)
        let size = CGSize(width: 300, height: 1200)
        let image = UIGraphicsImageRenderer(size: size).image { drawing in
            UIColor.black.setFill()
            drawing.fill(CGRect(origin: .zero, size: size))
        }
        let file = "plate-\(UUID().uuidString).png"

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        guard
            let data = image.pngData(),
            (try? data.write(to: directory.appendingPathComponent(file))) != nil
        else { return nil }

        return LocalBookFiles.imageSource(workId: workId, name: file)
    }
}
