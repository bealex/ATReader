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

/// Every way a plate can stand against the text around it, walked through forwards and backwards.
///
/// Each case checks that every line and every plate is set exactly once in either direction, and pins
/// the pages it is cut into as a row: `19` is a page of nineteen lines, `P` a plate at full size, `p`
/// one that gave up depth, `+` what shares a page, and `~3.5` how many lines a page stands short.
///
/// The rules the rows hold: a plate too deep to join the page its text runs out on moves down the
/// text where the lines after it can fill that page, and up the text where they can't; read backwards
/// the same, mirrored. Two plates in a row read backwards still leave a page short, there being no
/// plain text on the far side of them to fill it.
@MainActor
struct PlateCasesTests {
    private static let workId = BookNumbering.workId(sequence: 9997)
    private static let context = JustificationTests.testContext
    private static var perPage: Int { Int(context.textSize.height / context.style.pageLine) }

    enum Plate: String, Sendable {
        /// The whole depth of the page.
        case full
        /// About half of it.
        case half
    }

    /// One arrangement: lines before, what stands between, lines after.
    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        /// Lines before the first plate, as a share of a page past one full page.
        let before: Double
        let plates: [Plate]
        /// What stands right after the last plate.
        let between: String?
        let after: Int
        /// The pages the chapter is cut into, read from its start and from its end.
        let forward: String
        let backward: String

        var testDescription: String { name }
    }

    nonisolated static let cases: [Case] = [
        Case(name: "text runs out half a page before a full plate", before: 0.5, plates: [ .full ], between: nil, after: 40, forward: "26 | 26 | P | 23 ~0.9 | 4", backward: "title | 23 | P | 26 | 26 | 4"),
        Case(name: "a third of a page before a full plate", before: 0.33, plates: [ .full ], between: nil, after: 40, forward: "26 | 26 | P | 22", backward: "title | 26 | P | 26 | 22"),
        Case(name: "a full plate ends the chapter", before: 0.5, plates: [ .full ], between: nil, after: 0, forward: "26 | P | 13", backward: "title | 26 | P | 13"),
        Case(name: "a full plate with two lines after it ends the chapter", before: 0.5, plates: [ .full ], between: nil, after: 2, forward: "26 | P | 15", backward: "title | 26 | P | 15"),
        Case(name: "a full plate, then a heading", before: 0.5, plates: [ .full ], between: "<h2>Часть вторая</h2>", after: 40, forward: "26 | P | 17 | 26 | 10", backward: "title | 26 | P | 17 | 26 | 10"),
        Case(name: "a full plate, then a scene break", before: 0.5, plates: [ .full ], between: "<p>* * *</p>", after: 40, forward: "26 | P | 23 | 26 | 4", backward: "title | 26 | P | 23 | 26 | 4"),
        Case(name: "two full plates in a row", before: 0.5, plates: [ .full, .full ], between: nil, after: 40, forward: "26 | P | 26 | P | 23 ~0.9 | 4", backward: "title | 13 | 26 | P | P | 10 ~15.2 | 26 | 4"),
        Case(name: "a full plate opens the chapter", before: -1, plates: [ .full ], between: nil, after: 40, forward: "P | 26 | 14", backward: "title | P | 26 | 14"),
        Case(name: "half a page of text before a half plate", before: 0.5, plates: [ .half ], between: nil, after: 40, forward: "26 | 13+P+4 | 26 | 10", backward: "title | 26 | 13+P+4 | 26 | 10"),
        Case(name: "three quarters of a page before a half plate", before: 0.75, plates: [ .half ], between: nil, after: 40, forward: "26 | 19+p | 26 | 14", backward: "title | 26 | 19+p | 26 | 14"),
        Case(name: "a half plate ends the chapter", before: 0.75, plates: [ .half ], between: nil, after: 0, forward: "26 | 19+p", backward: "title | 26 | 19+p"),
    ]

    @Test(arguments: cases)
    func setsEverythingOnceEitherWay(_ arrangement: Case) async throws {
        let built = try #require(await Self.book(arrangement))
        let forward = await Self.forward(through: built.book)
        let backward = await Self.backward(through: built.book, from: try #require(forward.last?.page))

        #expect(Self.row(forward) == arrangement.forward)
        #expect(Self.row(backward) == arrangement.backward)

        for (direction, walk) in [ ("forward", forward), ("backward", backward) ] {
            let lines = walk.flatMap(\.lines)

            #expect(Set(lines) == built.lines, "\(direction) lost or invented a line")
            #expect(lines.count == built.lines.count, "\(direction) set a line twice")
            #expect(walk.reduce(0) { $0 + $1.plates.count } == arrangement.plates.count, "\(direction) lost a plate")
        }
    }

    // MARK: - The book

    private struct Seen {
        var page: BookPage
        var lines: [String]
        /// What the page sets, top to bottom: a count of lines, or a plate.
        var order: [String]
        var plates: [Bool]
        var shortfall: CGFloat
    }

    private static func row(_ pages: [Seen]) -> String {
        pages.map { page in
            page.order.joined(separator: "+") + (page.shortfall >= 0.5 ? String(format: " ~%.1f", page.shortfall) : "")
        }
        .joined(separator: " | ")
    }

    private static func words(_ index: Int) -> String { "Строка \(index)." }

    private static func book(_ arrangement: Case) async -> (book: BookLayout, lines: Set<String>)? {
        let before = arrangement.before < 0 ? 0 : perPage + Int(Double(perPage) * arrangement.before)
        var html = (0 ..< before).map { "<p>\(words($0))</p>" }

        for plate in arrangement.plates {
            guard let source = picture(plate) else { return nil }

            html.append("<img src=\"\(source)\">")
        }

        if let between = arrangement.between { html.append(between) }

        html += (before ..< before + arrangement.after).map { "<p>\(words($0))</p>" }

        let content = await ChapterContent.prepare(html: html.joined())
        let book = BookLayout(
            chapters: [ BookLayout.Chapter(id: 1, heading: ChapterHeading(), opensItsOwnPage: true) ],
            context: context,
            content: { _ in content }
        )

        return (book, Set((0 ..< before + arrangement.after).map(words)))
    }

    private static func seen(_ page: BookPage, in book: BookLayout) -> Seen {
        guard
            case let .text(pieces) = page.content
        else { return Seen(page: page, lines: [], order: [ "title" ], plates: [], shortfall: 0) }

        var order: [String] = []
        var plates: [Bool] = []
        var run = 0

        for piece in pieces {
            for line in piece.layout.typesetLines(on: piece.page) {
                guard line.isImage else {
                    if line.text.hasPrefix("Строка") { run += 1 }
                    continue
                }

                if run > 0 { order.append("\(run)") }

                run = 0

                let natural = piece.layout.typesetLines.first { $0.isImage && $0.text == line.text }?.height ?? line.height
                let whole = line.height >= natural - 0.5

                order.append(whole ? "P" : "p")
                plates.append(whole)
            }
        }

        if run > 0 { order.append("\(run)") }

        let text = pieces.map { $0.layout.pageText($0.page) }.joined(separator: "\n")
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

        return Seen(
            page: page,
            lines: lines.filter { $0.hasPrefix("Строка") },
            order: order.isEmpty ? [ "empty" ] : order,
            plates: plates,
            shortfall: book.shortfall(of: page)
        )
    }

    private static func forward(through book: BookLayout) async -> [Seen] {
        guard var page = await book.page(at: BookPosition(chapterId: 1, offset: 0)) else { return [] }

        var pages = [ seen(page, in: book) ]

        while let next = await book.page(after: page), pages.count < 60 {
            page = next
            pages.append(seen(page, in: book))
        }

        return pages
    }

    private static func backward(through book: BookLayout, from last: BookPage) async -> [Seen] {
        var page = last
        var pages = [ seen(page, in: book) ]

        while let previous = await book.page(before: page), pages.count < 60 {
            page = previous
            pages.insert(seen(page, in: book), at: 0)
        }

        return pages
    }

    private static func picture(_ plate: Plate) -> String? {
        let directory = LocalBookFiles.imagesDirectory(workId: workId)
        let size = plate == .full ? CGSize(width: 300, height: 1200) : CGSize(width: 600, height: 400)
        let image = UIGraphicsImageRenderer(size: size).image { drawing in
            UIColor.black.setFill()
            drawing.fill(CGRect(origin: .zero, size: size))
        }
        let file = "\(plate.rawValue)-\(UUID().uuidString).png"

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        guard
            let data = image.pngData(),
            (try? data.write(to: directory.appendingPathComponent(file))) != nil
        else { return nil }

        return LocalBookFiles.imageSource(workId: workId, name: file)
    }
}
