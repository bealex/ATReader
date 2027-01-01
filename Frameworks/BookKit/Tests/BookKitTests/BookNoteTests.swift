//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation
import Testing

@testable import BookKit

/// What the reader takes to be a note, and what it leaves as ordinary text.
///
/// The markup is invented, as everything in these tests is. What is being checked is the shape a note
/// takes, not any one book's spelling of it.
struct BookNoteTests {
    @Test
    func anAnchorIntoTheChapterIsANote() throws {
        let chapter = BookHTML.chapter(
            from: """
                <p>Kilo lima<a href="#n1">1</a> mike.</p>
                <p id="n1">A note about the lima.</p>
                """
        )

        #expect(chapter.paragraphs.count == 1)
        #expect(chapter.paragraphs[0].text == "Kilo lima1 mike.")

        let mark = try #require(chapter.paragraphs[0].notes.first)
        #expect(mark.range == NSRange(location: 9, length: 1))
        #expect(chapter.notes[mark.noteId]?.text == "A note about the lima.")
        #expect(chapter.notes[mark.noteId]?.marker == "1")
    }

    @Test
    func aBracketedNumberWithALaterParagraphOpeningOnItIsANote() throws {
        let chapter = BookHTML.chapter(
            from: """
                <p>Kilo lima<span>[1]</span> mike, oscar[2] papa.</p>
                <p>Quebec.</p>
                <p><span><span>[1]</span></span><span>A note about the lima.</span></p>
                <p>[2] A note about the oscar.</p>
                """
        )

        #expect(chapter.paragraphs.map(\.text) == [ "Kilo lima[1] mike, oscar[2] papa.", "Quebec." ])

        let marks = chapter.paragraphs[0].notes
        #expect(marks.map(\.range) == [ NSRange(location: 9, length: 3), NSRange(location: 24, length: 3) ])
        #expect(chapter.notes[marks[0].noteId]?.text == "A note about the lima.")
        #expect(chapter.notes[marks[1].noteId]?.text == "A note about the oscar.")
    }

    @Test
    func aBracketedNumberWithNothingOpeningOnItLaterStaysText() {
        let chapter = BookHTML.chapter(from: "<p>[1] Kilo.</p><p>Lima[1] mike.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "[1] Kilo.", "Lima[1] mike." ])
        #expect(chapter.notes.isEmpty)
    }

    /// The whole point of leaving the marker alone: a reading position counts these characters.
    @Test
    func theMarkerKeepsTheCharactersTheTextGaveIt() {
        let noted = BookHTML.chapter(from: "<p>Kilo<a href=\"#n1\">[12]</a> lima.</p><p id=\"n1\">Note.</p>")
        let plain = BookHTML.chapter(from: "<p>Kilo[12] lima.</p>")

        #expect(noted.paragraphs[0].text == plain.paragraphs[0].text)
        #expect(noted.paragraphs[0].notes.first?.range == NSRange(location: 4, length: 4))
    }

    @Test
    func theBlockHoldingANoteLeavesTheChapter() {
        let chapter = BookHTML.chapter(
            from: """
                <p>November<a href="#n1">1</a>.</p>
                <p>Oscar papa.</p>
                <div id="n1"><p>The note.</p></div>
                """
        )

        #expect(chapter.paragraphs.map(\.text) == [ "November1.", "Oscar papa." ])
        #expect(chapter.notes.count == 1)
    }

    /// A note that opens with its own marker as a way back to the text: there is nowhere to go back to.
    @Test
    func aNoteDropsTheLinkBackToTheText() throws {
        let chapter = BookHTML.chapter(
            from: """
                <p>Quebec<a href="#n1">3</a>.</p>
                <p id="n1"><a href="#r1">3</a> Romeo sierra.</p>
                """
        )

        let mark = try #require(chapter.paragraphs[0].notes.first)
        #expect(chapter.notes[mark.noteId]?.text == "Romeo sierra.")
    }

    @Test
    func anAnchorCarryingItsOwnWordsIsANote() throws {
        let chapter = BookHTML.chapter(from: "<p>Tango<a title=\"Uniform victor.\">*</a> whiskey.</p>")

        let mark = try #require(chapter.paragraphs[0].notes.first)
        #expect(chapter.paragraphs[0].text == "Tango* whiskey.")
        #expect(chapter.notes[mark.noteId]?.text == "Uniform victor.")
    }

    @Test
    func twoNotesInOneParagraphAreBothPlaced() {
        let chapter = BookHTML.chapter(
            from: """
                <p>Xray<a href="#a">1</a> yankee<a href="#b">2</a>.</p>
                <p id="a">First.</p><p id="b">Second.</p>
                """
        )

        #expect(chapter.paragraphs[0].text == "Xray1 yankee2.")
        #expect(chapter.paragraphs[0].notes.map(\.location) == [ 4, 12 ])
        #expect(chapter.notes.count == 2)
    }

    /// A link out of the book is not a note, and is left as the text it always was.
    @Test
    func anOrdinaryLinkIsNotANote() {
        let chapter = BookHTML.chapter(from: "<p>Alfa <a href=\"https://example.com\">bravo</a> charlie.</p>")

        #expect(chapter.paragraphs[0].text == "Alfa bravo charlie.")
        #expect(chapter.paragraphs[0].notes.isEmpty)
        #expect(chapter.notes.isEmpty)
    }

    /// An anchor pointing at nothing this chapter carries stays text, rather than opening an empty popup.
    @Test
    func anAnchorWithNoNoteBehindItIsLeftAlone() {
        let chapter = BookHTML.chapter(from: "<p>Delta<a href=\"#gone\">1</a> echo.</p>")

        #expect(chapter.paragraphs[0].text == "Delta1 echo.")
        #expect(chapter.paragraphs[0].notes.isEmpty)
    }

    /// A note nothing points at would otherwise be a paragraph the reader silently lost.
    @Test
    func aBlockNothingPointsAtStaysInTheChapter() {
        let chapter = BookHTML.chapter(from: "<p>Foxtrot.</p><p id=\"loose\">Golf hotel.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "Foxtrot.", "Golf hotel." ])
        #expect(chapter.notes.isEmpty)
    }

    /// A note is named by its figure where it is shown, so the same figure at the head of its words
    /// would read as the note's first word.
    @Test
    func aNoteDropsTheFigureThatNamesIt() throws {
        let chapter = BookHTML.chapter(
            from: """
                <p>Alfa<a href="#n15">[15]</a>.</p>
                <p id="n15">15 Bravo charlie delta.</p>
                """
        )

        let mark = try #require(chapter.paragraphs[0].notes.first)
        #expect(chapter.notes[mark.noteId]?.marker == "[15]")
        #expect(chapter.notes[mark.noteId]?.text == "Bravo charlie delta.")
    }

    /// Only the figure that named it goes. A note opening on some other number keeps it.
    @Test
    func aNoteKeepsANumberThatIsNotItsOwn() throws {
        let chapter = BookHTML.chapter(
            from: """
                <p>Echo<a href="#n2">2</a>.</p>
                <p id="n2">1920 was the year.</p>
                """
        )

        let mark = try #require(chapter.paragraphs[0].notes.first)
        #expect(chapter.notes[mark.noteId]?.text == "1920 was the year.")
    }

    @Test
    func aTagThatMerelyStartsWithAIsNotAnAnchor() {
        let chapter = BookHTML.chapter(from: "<p>India <abbr title=\"juliett\">JLT</abbr> kilo.</p>")

        #expect(chapter.paragraphs[0].text == "India JLT kilo.")
        #expect(chapter.paragraphs[0].notes.isEmpty)
    }

    // MARK: - Hand-typed notes

    @Test
    func aStarredWordWithItsNoteInTheNextParagraphIsANote() {
        let chapter = BookHTML.chapter(from: "<p>Kilo lima* mike.</p><p>* A note about the lima.</p><p>Oscar.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "Kilo lima* mike.", "Oscar." ])
        #expect(chapter.paragraphs[0].notes.map(\.range) == [ NSRange(location: 9, length: 1) ])
        #expect(chapter.notes[chapter.paragraphs[0].notes[0].noteId]?.text == "A note about the lima.")
    }

    @Test
    func oneAndTwoStarsInAParagraphFindTheirOwnNotes() {
        let chapter = BookHTML.chapter(from: "<p>Kilo* lima** mike.</p><p>* One.</p><p>** Two.</p>")
        let marks = chapter.paragraphs[0].notes

        #expect(chapter.paragraphs.map(\.text) == [ "Kilo* lima** mike." ])
        #expect(marks.map(\.range) == [ NSRange(location: 4, length: 1), NSRange(location: 10, length: 2) ])
        #expect(marks.map { chapter.notes[$0.noteId]?.text } == [ "One.", "Two." ])
    }

    @Test
    func aStarInsideAWordOrBeforeOneIsNotAMark() {
        let html = "<p>Иди ты в ж*пу, урон (1–6)*Сила.</p><p>* Звезда.</p>"
        let chapter = BookHTML.chapter(from: html)

        #expect(chapter.paragraphs.count == 2)
        #expect(chapter.notes.isEmpty)
    }

    @Test
    func aParagraphOpeningOnAStarFarFromItsMarkStaysText() {
        let chapter = BookHTML.chapter(from: "<p>Kilo lima*.</p><p>Mike.</p><p>* Oscar.</p><p>Papa.</p>")

        #expect(chapter.paragraphs.count == 4)
        #expect(chapter.notes.isEmpty)
    }

    @Test
    func aSuperscriptNumberIsAMark() {
        let chapter = BookHTML.chapter(from: "<p>Kilo lima¹ mike.</p><p>¹ A note.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "Kilo lima¹ mike." ])
        #expect(chapter.notes[chapter.paragraphs[0].notes[0].noteId]?.text == "A note.")
    }

    /// Closing notes after a row of marks run on over the paragraphs that open on no mark of their own.
    @Test
    func aNoteAfterTheClosingMarksRunsOverSeveralParagraphs() {
        let chapter = BookHTML.chapter(
            from: """
                <p>Kilo[1] lima[2].</p>
                <p>November.</p>
                <p style="text-align:center">***</p>
                <p><span>[1]</span> Mike one.</p><p>Mike two.</p><p>Mike three.</p>
                <p><span>[2]</span> Oscar.</p>
                """
        )

        #expect(chapter.paragraphs.map(\.text) == [ "Kilo[1] lima[2].", "November." ])

        let marks = chapter.paragraphs[0].notes
        let line = "\u{2028}"
        #expect(chapter.notes[marks[0].noteId]?.text == "Mike one.\(line)Mike two.\(line)Mike three.")
        #expect(chapter.notes[marks[1].noteId]?.text == "Oscar.")
    }

    @Test
    func withoutClosingMarksAParagraphAfterTheNotesEndsThem() {
        let chapter = BookHTML.chapter(from: "<p>Kilo[1].</p><p>Lima.</p><p>[1] Mike.</p><p>Oscar.</p>")

        #expect(chapter.paragraphs.count == 4)
        #expect(chapter.notes.isEmpty)
    }
}
