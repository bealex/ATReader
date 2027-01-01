//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import CoreGraphics
import Foundation
import Testing

@testable import BookRenderer

/// A plate too deep to share its page with more than a few lines leaves the text before it short of a
/// page, and that shortfall belongs to the one page the plate follows rather than to every page before it.
///
/// The numbers are a folded Duo's: a 524-point column, a 26.62-point line, and a plate the whole depth of
/// the column, three pages ahead of the reader.
struct ShortBeforePlateTests {
    private static let line: CGFloat = 26.62
    private static let depth: CGFloat = 524

    private func text(_ index: Int) -> PageCutter.Slug {
        PageCutter.Slug(
            characters: NSRange(location: index * 10, length: 10),
            height: Self.line,
            leastHeight: Self.line,
            titleAir: 0,
            startsParagraph: true,
            endsParagraph: true,
            endsWithHyphen: false,
            isHeading: false,
            isImage: false
        )
    }

    private func plate(_ index: Int) -> PageCutter.Slug {
        PageCutter.Slug(
            characters: NSRange(location: index * 10, length: 1),
            height: Self.depth,
            leastHeight: Self.depth - Self.depth * ChapterLayout.Rules.plateGivesUp,
            titleAir: 0,
            startsParagraph: true,
            endsParagraph: true,
            endsWithHyphen: false,
            isHeading: false,
            isImage: true
        )
    }

    private func cutter(_ slugs: [PageCutter.Slug], reachesEnd: Bool) -> PageCutter {
        var cutter = PageCutter(slugs: slugs, depth: Self.depth, pageLine: Self.line, referenceLineHeight: 22)

        cutter.reachesEnd = reachesEnd
        return cutter
    }

    /// What the reader cuts from: its window stops just past the plate, short of the chapter's end.
    @Test
    func fillsThePageInFrontOfTheReader() {
        let slugs = (0 ..< 50).map(text) + [ plate(50) ]
        let limit = cutter(slugs, reachesEnd: false).end(from: 0, room: Self.depth)

        #expect(limit >= 19, "the page took \(limit) lines")
    }

    @Test
    func leavesOnlyThePageBeforeThePlateShort() {
        let slugs = (0 ..< 50).map(text) + [ plate(50) ] + (51 ..< 90).map(text)
        let pages = cutter(slugs, reachesEnd: true).cutFromTheStart().pages
        let beforePlate = pages.prefix { !$0.lines.contains(50) }

        #expect(beforePlate.dropLast().allSatisfy { $0.lines.count >= 19 }, "\(beforePlate.map(\.lines))")
    }
}
