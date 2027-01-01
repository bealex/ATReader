//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookRenderer
import CoreGraphics
import SwiftUI
import Testing

/// Which devices read as one page and which as two, and where a spread puts them.
struct PageSpreadTests {
    private static let phone = CGSize(width: 393, height: 852)
    private static let phoneOnItsSide = CGSize(width: 956, height: 440)
    private static let pad = CGSize(width: 834, height: 1194)
    private static let padOnItsSide = CGSize(width: 1194, height: 834)
    private static let smallPad = CGSize(width: 744, height: 1133)

    private func spread(
        _ sheet: CGSize,
        safeArea: EdgeInsets = EdgeInsets(),
        margins: Double = 24,
        textSize: Double = PageSpreadTests.textSize
    ) -> PageSpread {
        PageSpread(sheet: sheet, safeArea: safeArea, margins: margins, textSize: textSize)
    }

    private func bands(top: CGFloat, sides: CGFloat = 0, bottom: CGFloat) -> EdgeInsets {
        EdgeInsets(top: top, leading: sides, bottom: bottom, trailing: sides)
    }

    /// The air outside a page's text: what the spread left around it, and the page's own margin.
    private func airAtTheEdge(_ spread: PageSpread, margins: CGFloat = PageSpreadTests.margins) -> CGFloat {
        spread.inset + margins
    }

    /// The air between the two pages of a spread, which is both their margins and the binding.
    private func airInTheBinding(_ spread: PageSpread, margins: CGFloat = PageSpreadTests.margins) -> CGFloat {
        spread.gutter + margins * 2
    }

    private static let textSize: Double = 19
    private static let margins: CGFloat = 24
    /// A spread compares in `CGFloat`, and `#expect` reads a `Double` against one as unequal however
    /// alike their bits.
    private static let leastBinding: CGFloat = 16

    /// The widest a page's text ever runs, which is the longest measure the spread allows. The margins
    /// are taken out of that measure rather than added around it, so they never widen the page.
    private static let widestMeasure: CGFloat = 36 * textSize

    @Test
    func standsOnePageOnAPhone() {
        let one = spread(Self.phone, safeArea: bands(top: 59, bottom: 34))

        #expect(one.columns == 1)
        #expect(one.pageSize.width == Self.phone.width)
        #expect(one.inset == 0)
    }

    /// The page a phone has always set, to the point. A page measured any differently would re-measure
    /// every book on every phone the moment it updated.
    @Test
    func leavesAPhoneExactlyAsItWas() {
        let one = spread(Self.phone, safeArea: bands(top: 59, bottom: 34))

        #expect(one.pageSize == Self.phone)
        #expect(one.pageSafeArea == bands(top: 59, bottom: 34))
        #expect(one.gutter == 0)
    }

    /// A phone folded part way and held on its side is a book: a page either side of the fold, mirrored
    /// about it, whichever side the device keeps its band on.
    @Test
    func bindsTwoPagesAtTheFold() {
        let sheet = CGSize(width: 678, height: 466)
        let book = PageSpread(
            sheet: sheet,
            safeArea: EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0),
            margins: 24,
            textSize: Self.textSize,
            bindsAtMiddle: true
        )
        let middle = sheet.width / 2

        #expect(book.columns == 2)
        #expect(book.origin(ofColumn: 0) + book.pageSize.width <= middle)
        #expect(book.origin(ofColumn: 1) >= middle)
        #expect(middle - (book.origin(ofColumn: 0) + book.pageSize.width) == book.origin(ofColumn: 1) - middle)
        #expect(book.origin(ofColumn: 0) >= 84, "the left page stood under the device's band")
    }

    /// The foot stands over the home indicator's band on a phone whose head stands lower still, and no
    /// higher than the head where the top keeps nothing, as an unfolded phone's does.
    @Test
    func standsTheFootNoHigherThanTheHead() {
        #expect(spread(Self.phone, safeArea: bands(top: 59, bottom: 34)).footBand == 34)
        #expect(spread(CGSize(width: 466, height: 678), safeArea: bands(top: 0, bottom: 34)).footBand == 20)
    }

    /// A phone is narrower than any measure, at every size the reader can set the text to, so nothing
    /// about the measure ever reaches it.
    @Test
    func fillsAPhoneAtEverySize() {
        for size in [ 14.0, 19.0, 30.0 ] {
            let one = spread(Self.phone, safeArea: bands(top: 59, bottom: 34), textSize: size)

            #expect(one.columns == 1)
            #expect(one.pageSize.width == Self.phone.width)
        }
    }

    /// A large phone on its side has the width for two pages and the depth to keep them page-shaped,
    /// so it opens like a small book rather than running one line the whole way across.
    @Test
    func standsTwoPagesOnAPhoneTurnedOnItsSide() {
        let two = spread(Self.phoneOnItsSide, safeArea: bands(top: 0, sides: 59, bottom: 21))

        #expect(two.columns == 2)
        #expect(two.pageSize.width <= two.pageSize.height)
    }

    /// A window with the width for two pages and not the depth keeps one, held to a measure.
    @Test
    func keepsOnePageWhereTwoWouldComeOutLandscape() {
        let one = spread(CGSize(width: 1200, height: 380))

        #expect(one.columns == 1)
        #expect(one.pageSize.width == Self.widestMeasure)
    }

    @Test
    func centresTheOnePageItHoldsToAMeasure() {
        let sheet = CGSize(width: 1200, height: 380)
        let one = spread(sheet)

        #expect(one.inset == (sheet.width - one.pageSize.width) / 2)
    }

    /// An edge with no notch and no indicator behind it still keeps room for the running head, so the
    /// head and the page number are not one against the glass and the other lifted clear of it.
    @Test
    func keepsABandAtTheHeadAndFootWhereTheDeviceAsksForNone() {
        let laid = spread(Self.phoneOnItsSide, safeArea: bands(top: 0, sides: 59, bottom: 21))

        #expect(laid.pageSafeArea.top >= 20)
        #expect(laid.pageSafeArea.bottom == 21)
    }

    @Test
    func standsTwoPagesOnAPad() {
        for sheet in [ Self.pad, Self.padOnItsSide ] {
            let two = spread(sheet, safeArea: bands(top: 24, bottom: 20))

            #expect(two.columns == 2)
            #expect(airInTheBinding(two) >= Self.leastBinding)
        }
    }

    /// The air at the edges of a spread is the air in its binding, so the text stands evenly across the
    /// sheet instead of being pushed out to the sides by whatever the measure left over.
    @Test
    func partsTheTwoPagesAsWidelyAsItPartsThemFromTheEdges() {
        for sheet in [ Self.pad, Self.padOnItsSide, CGSize(width: 1366, height: 1024) ] {
            for margins: CGFloat in [ 0, 24, 60 ] {
                let two = spread(sheet, safeArea: bands(top: 24, bottom: 20), margins: margins)

                guard two.columns == 2 else { continue }

                #expect(
                    abs(airAtTheEdge(two, margins: margins) - airInTheBinding(two, margins: margins)) < 0.001,
                    "the bands came out uneven on \(sheet) at \(margins)"
                )
            }
        }
    }

    /// A reader who has turned the margins off altogether still gets the least a binding takes, and
    /// nothing more: the point of no margins is a page that runs to the edge of the glass.
    @Test
    func partsTwoPagesWhereThereAreNoMarginsToPartThem() {
        let two = spread(Self.pad, safeArea: bands(top: 24, bottom: 20), margins: 0)

        #expect(two.columns == 2)
        #expect(two.gutter == Self.leastBinding)
        #expect(two.inset == Self.leastBinding)
    }

    /// Widening the margins narrows the text rather than widening the page around it, on one column or
    /// two. A margin that left the measure alone is the one thing a margin may not do.
    @Test
    func theMarginsNarrowTheText() {
        for sheet in [ Self.phone, Self.pad, Self.padOnItsSide ] {
            let narrow = spread(sheet, margins: 8)
            let wide = spread(sheet, margins: 24)

            #expect(narrow.columns == wide.columns)
            #expect(
                wide.pageSize.width - 24 * 2 < narrow.pageSize.width - 8 * 2,
                "the measure did not narrow on \(sheet)"
            )
        }
    }

    /// Where the margins narrow the columns past reading, the spread gives up the second page and the
    /// measure comes out wider than it was, which is the one time a wider margin widens the text.
    @Test
    func widensTheTextWhereWideMarginsCostTheSecondPage() {
        let two = spread(Self.pad, margins: 24)
        let one = spread(Self.pad, margins: 60)

        #expect(two.columns == 2)
        #expect(one.columns == 1)
        #expect(one.pageSize.width - 60 * 2 > two.pageSize.width - 24 * 2)
    }

    /// Both pages are measured the same, or a chapter set for one would have to be set again for the
    /// other.
    @Test
    func measuresBothPagesAlike() {
        let two = spread(Self.pad, safeArea: bands(top: 24, bottom: 20))

        #expect(two.pageSafeArea.leading == 0)
        #expect(two.pageSafeArea.trailing == 0)
        #expect(two.origin(ofColumn: 1) - two.origin(ofColumn: 0) == two.pageSize.width + two.gutter)
    }

    @Test
    func laysTheSpreadOutSymmetrically() {
        let two = spread(Self.pad, safeArea: bands(top: 24, bottom: 20))
        let taken = two.pageSize.width * 2 + two.gutter

        #expect(two.inset == (Self.pad.width - taken) / 2)
        #expect(two.origin(ofColumn: 1) + two.pageSize.width == Self.pad.width - two.inset)
    }

    /// A pad given a third of the screen is a phone, and reads like one.
    @Test
    func putsANarrowWindowBackToOnePage() {
        #expect(spread(CGSize(width: 375, height: 1194)).columns == 1)
        #expect(spread(CGSize(width: 570, height: 834)).columns == 1)
    }

    /// Margins are the reader's, and a reader who wants them wide enough wants one page.
    @Test
    func putsAPadBackToOnePageUnderWideMargins() {
        #expect(spread(Self.pad, margins: 100).columns == 1)
    }

    /// The measure is counted in the book's own text, so a reader who sets the text large enough gets
    /// one page where the same device gave two. Two columns of a dozen words are worth less than one
    /// page that reads.
    @Test
    func putsASheetBackToOnePageWhereTheTextOutgrewTheColumns() {
        #expect(spread(Self.smallPad, textSize: 14).columns == 2)
        #expect(spread(Self.smallPad, textSize: 24).columns == 1)
        #expect(spread(Self.phoneOnItsSide, safeArea: bands(top: 0, sides: 59, bottom: 21), textSize: 26).columns == 1)
    }

    /// A page holds the same number of characters however large the text is set, which is what a
    /// measure is for.
    @Test
    func widensThePageWithTheText() {
        let sheet = CGSize(width: 1600, height: 1200)

        #expect(spread(sheet, textSize: 14).pageSize.width < spread(sheet, textSize: 24).pageSize.width)
    }

    @Test
    func neverRunsAPageWiderThanTheMeasureAllows() {
        for sheet in [ Self.phone, Self.phoneOnItsSide, Self.pad, Self.padOnItsSide, CGSize(width: 1024, height: 1366) ] {
            let laid = spread(sheet)

            #expect(laid.pageSize.width <= Self.widestMeasure)
        }
    }

    @Test
    func findsThePageAPointLandedOn() {
        let two = spread(Self.pad, safeArea: bands(top: 24, bottom: 20))

        #expect(two.column(containing: two.origin(ofColumn: 0) + 10) == 0)
        #expect(two.column(containing: two.origin(ofColumn: 1) + 10) == 1)
        // The binding belongs to the page after it, the way a gap between words does.
        #expect(two.column(containing: two.origin(ofColumn: 1) - two.gutter / 4) == 1)
    }

    @Test
    func carriesAPointOntoItsPageAndARectangleBack() {
        let two = spread(Self.pad, safeArea: bands(top: 24, bottom: 20))
        let point = CGPoint(x: two.origin(ofColumn: 1) + 30, y: 100)

        #expect(two.onPage(point, column: 1) == CGPoint(x: 30, y: 100))
        #expect(two.onSheet(CGRect(x: 30, y: 100, width: 5, height: 5), column: 1).minX == point.x)
    }

    @Test
    func givesAPhoneOnlyOneColumnToFindAPointIn() {
        let one = spread(Self.phone, safeArea: bands(top: 59, bottom: 34))

        #expect(one.column(containing: 0) == 0)
        #expect(one.column(containing: Self.phone.width - 1) == 0)
    }
}
