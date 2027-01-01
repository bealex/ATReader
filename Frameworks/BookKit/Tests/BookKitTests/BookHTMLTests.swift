//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation
import Testing

@testable import BookKit

/// The fixtures below are generated nonsense — the service's own payloads never enter the repository.
struct BookHTMLTests {
    @Test
    func readsALinkAndWhereItLands() {
        let html = """
            <p>See <a href="#place">the second part</a> for more.</p>
            <p data-anchor="place">The second part.</p>
            """
        let read = BookHTML.chapter(from: html)

        #expect(read.paragraphs.count == 2)

        let link = read.paragraphs[0].links.first

        #expect(link?.target == "place")
        #expect(link.map { (read.paragraphs[0].text as NSString).substring(with: $0.range) } == "the second part")
        #expect(read.paragraphs[1].anchor == "place")
        // A link is not a note: nothing is lifted out of the text and shown beside it.
        #expect(read.notes.isEmpty)
    }

    @Test
    func keepsAMarkerANoteRatherThanALink() {
        let html = "<p>Alpha<a href=\"#n1\">1</a> bravo.</p><div id=\"n1\">The note itself.</div>"
        let read = BookHTML.chapter(from: html)

        #expect(read.notes.count == 1)
        #expect(read.paragraphs[0].links.isEmpty)
        #expect(read.paragraphs[0].notes.count == 1)
    }

    @Test
    func keepsALineTheBookBrokeItself() {
        let read = BookHTML.paragraphs(from: "<p>Alpha bravo<br>Charlie delta</p>")

        // Still one paragraph, with a line of its own inside it. A newline here would end the
        // paragraph for the typesetter, stranding a short line in the middle of a justified column.
        #expect(read.count == 1)
        #expect(read[0].text == "Alpha bravo\u{2028}Charlie delta")
        #expect(!read[0].text.contains("\n"))
    }

    @Test
    func dropsWhatTheBookUsedToIndentABrokenLine() {
        let read = BookHTML.paragraphs(from: "<p>Alpha bravo <br>&nbsp;&nbsp;&nbsp;Charlie delta</p>")

        #expect(read[0].text == "Alpha bravo\u{2028}Charlie delta")
    }

    @Test
    func splitsParagraphsAndDropsMarkup() {
        let html = "<p>Alpha <em>bravo</em> charlie.</p><p>Delta&nbsp;echo &mdash; foxtrot.</p>"
        let paragraphs = BookHTML.paragraphs(from: html)

        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].text == "Alpha bravo charlie.")
        #expect(paragraphs[1].text == "Delta\u{00A0}echo — foxtrot.")
    }

    @Test
    func detectsCenteredParagraphs() {
        let html = "<p style=\"text-align: center;\">Golf hotel</p><p>India juliett</p>"
        let paragraphs = BookHTML.paragraphs(from: html)

        #expect(paragraphs[0].isCentered)
        #expect(!paragraphs[1].isCentered)
    }

    /// The service's own books align a scene break themselves; a few leave it in a justified paragraph.
    @Test
    func centresASceneBreakWhateverTheMarkupSays() {
        let html = """
            <p style="text-align:justify">* * *</p><p style="text-align:justify">***</p>\
            <p style="text-align:justify">November * oscar</p>
            """
        let paragraphs = BookHTML.paragraphs(from: html)

        #expect(paragraphs[0].isCentered)
        #expect(paragraphs[1].isCentered)
        #expect(!paragraphs[2].isCentered)
    }

    @Test
    func collapsesTheSourcesOwnNewlines() {
        let paragraphs = BookHTML.paragraphs(from: "<p>Kilo\n  Lima\tMike</p>")

        #expect(paragraphs.count == 1)
        #expect(paragraphs[0].text == "Kilo Lima Mike")
    }

    @Test
    func keepsANonBreakingSpace() {
        let paragraphs = BookHTML.paragraphs(from: "<p>Kilo&nbsp;Lima</p>")

        #expect(paragraphs[0].text == "Kilo\u{00A0}Lima")
    }

    @Test
    func fallsBackToBareText() {
        let paragraphs = BookHTML.paragraphs(from: "Mike november oscar")

        #expect(paragraphs.count == 1)
        #expect(paragraphs[0].text == "Mike november oscar")
    }

    @Test
    func skipsEmptyParagraphs() {
        let paragraphs = BookHTML.paragraphs(from: "<p></p><p>   </p><p>Papa</p>")

        #expect(paragraphs.count == 1)
        #expect(paragraphs[0].text == "Papa")
    }

    /// A chapter as long as a novel reads in one pass. Looking for the next picture from every paragraph
    /// read the whole rest of a chapter that had none left, once per paragraph, and a novel set as one
    /// chapter took minutes to open.
    @Test
    func aLongChapterWithOnePictureReadsInOnePass() {
        let paragraph = "<p>Жулдыбр кармоздел и вострыня пелькует, трямбла снова кувырнется.</p>"
        let html = "<img src=\"cover.jpg\">" + String(repeating: paragraph, count: 4000)
        let clock = ContinuousClock()

        let took = clock.measure {
            let paragraphs = BookHTML.paragraphs(from: html)

            #expect(paragraphs.count == 4001)
            #expect(paragraphs[0].imageSource == "cover.jpg")
        }

        #expect(took < .seconds(2))
    }

    @Test
    func aCentredLineWhollyInItalicsIsVerse() {
        let verse = BookHTML.paragraphs(from: "<p style=\"text-align: center\"><em>Kilo lima,</em></p>")
        let plain = BookHTML.paragraphs(from: "<p style=\"text-align: center\">Kilo lima,</p>")
        let partly = BookHTML.paragraphs(from: "<p style=\"text-align: center\"><em>Kilo</em> lima,</p>")
        let leftAligned = BookHTML.paragraphs(from: "<p><em>Kilo lima,</em></p>")

        #expect(verse.first?.isVerse == true)
        #expect(plain.first?.isVerse == false)
        #expect(partly.first?.isVerse == false)
        #expect(leftAligned.first?.isVerse == false)
    }
}
