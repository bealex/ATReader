//
//  Copyright © 2026 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation

/// A note the text points at: what it says, and the marker standing for it on the page.
public struct BookNote: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    /// The marker as the text itself writes it, `1` or `[1]`. Kept rather than renumbered, because a
    /// reading position counts these characters.
    public let marker: String
    public let text: String

    public init(id: String, marker: String, text: String) {
        self.id = id
        self.marker = marker
        self.text = text
    }
}

/// Where a note's marker stands in a paragraph's own text.
///
/// Counted in the text as it arrived, the way a reading position is, so the typesetter's own soft
/// hyphens and word joiners don't move it.
public struct NoteMark: Codable, Sendable, Hashable {
    public let location: Int
    public let length: Int
    public let noteId: String

    public init(location: Int, length: Int, noteId: String) {
        self.location = location
        self.length = length
        self.noteId = noteId
    }

    public var range: NSRange { NSRange(location: location, length: length) }
}

/// A stretch of a paragraph set off the line: a formula's lowered figure, or a lifted one.
///
/// Counted the way a note marker is, in the characters the text arrived with, so a reading position
/// means the same whether or not the typesetter has been through it.
public struct ScriptMark: Codable, Sendable, Hashable {
    public enum Place: String, Codable, Sendable {
        case below
        case above
    }

    public let location: Int
    public let length: Int
    public let place: Place

    public init(location: Int, length: Int, place: Place) {
        self.location = location
        self.length = length
        self.place = place
    }

    public var range: NSRange { NSRange(location: location, length: length) }
}

/// A stretch of a paragraph set apart from the text around it: slanted, or set bold.
///
/// Counted the way a note marker is, in the characters the text arrived with, so a reading position
/// means the same whether or not the typesetter has been through it. Two marks may cover the same
/// stretch, which is how a phrase set both ways is written down.
public struct StyleMark: Codable, Sendable, Hashable {
    public enum Emphasis: String, Codable, Sendable {
        case italic
        case bold
    }

    public let location: Int
    public let length: Int
    public let emphasis: Emphasis

    public init(location: Int, length: Int, emphasis: Emphasis) {
        self.location = location
        self.length = length
        self.emphasis = emphasis
    }

    public var range: NSRange { NSRange(location: location, length: length) }
}

/// A stretch of a paragraph that points somewhere else in the book.
///
/// Counted the way a note marker is, in the characters the text arrived with. What it points at is the
/// name the whole book knows that place by, which is what an anchor on some other block answers to.
public struct LinkMark: Codable, Sendable, Hashable {
    public let location: Int
    public let length: Int
    public let target: String

    public init(location: Int, length: Int, target: String) {
        self.location = location
        self.length = length
        self.target = target
    }

    public var range: NSRange { NSRange(location: location, length: length) }
}

/// One laid-out block of a chapter: a paragraph of text, or a picture or a table standing on its own.
public struct Paragraph: Codable, Sendable, Identifiable, Hashable {
    public let id: Int
    public let text: String
    /// Author-centred lines (scene breaks, epigraphs) carry a `text-align: center` style.
    public let isCentered: Bool
    /// What the block's `<img>` pointed at, on a block that is a picture rather than text. Whoever
    /// lays the chapter out decides what a source resolves to, and drops the block where nothing
    /// answers to it.
    public let imageSource: String?
    /// The table the block sets out, on a block that is one rather than text.
    public let table: BookTable?
    /// What level of title this block is, or nothing where it is ordinary text. One is the biggest.
    public let titleLevel: Int?
    /// The note markers standing in this paragraph, in the order they stand in it.
    public let notes: [NoteMark]
    /// The stretches of it set off the line, in the order they stand in it.
    public let scripts: [ScriptMark]
    /// The stretches of it the book set apart, in the order they stand in it.
    public let styles: [StyleMark]
    /// How deep in a list this block stands, or nothing where it is ordinary text. The mark an item
    /// opens with is part of its own text, so only the indent is left to say.
    public let listLevel: Int?
    /// The block is written from the right, which sets it and turns its pages the other way round.
    public let isRightToLeft: Bool
    /// The block stands against the right edge, which is where a book sets a signature or a date.
    public let isRightAligned: Bool
    /// The block is held off both edges, which is how a book sets a passage quoted at length.
    public let isInset: Bool
    /// The block names whose words the quotation above it were, rather than being part of them.
    public let isSource: Bool
    /// The block is a line the book set as verse, which is never justified and never broken to fill a
    /// measure: a line too long for the column runs over rather than wrapping like prose.
    public let isVerse: Bool
    /// The places in this block that point elsewhere in the book, in the order they stand in it.
    public let links: [LinkMark]
    /// What the book knows this block by, where something in it points here. A link lands on a block
    /// rather than on a letter, which is as near as a reader needs to be put.
    public let anchor: String?

    /// True where the block stands for a break in the scene rather than carrying words.
    ///
    /// It divides what stands above it from what stands below, so it says nothing at the head of a
    /// page, where the page break has already done the dividing. Which rows of marks count is
    /// `BookHTML.isSceneBreak(_:)`, the same test that centres one wherever a book leaves it, so the
    /// two can never drift apart and start disagreeing about what a break is.
    public var isSceneBreak: Bool {
        guard titleLevel == nil, !isImage, !isVerse else { return false }

        return BookHTML.isSceneBreak(text)
    }

    /// The block holds only marks, a row of stars or a lone ellipsis, and stands apart from the text
    /// either side of it.
    public var isSeparator: Bool {
        guard titleLevel == nil, !isImage else { return false }

        return isSceneBreak || BookHTML.isMarksOnly(text)
    }

    public init(
        id: Int,
        text: String,
        isCentered: Bool,
        imageSource: String? = nil,
        table: BookTable? = nil,
        titleLevel: Int? = nil,
        notes: [NoteMark] = [],
        scripts: [ScriptMark] = [],
        styles: [StyleMark] = [],
        listLevel: Int? = nil,
        isRightToLeft: Bool = false,
        links: [LinkMark] = [],
        anchor: String? = nil,
        isRightAligned: Bool = false,
        isInset: Bool = false,
        isSource: Bool = false,
        isVerse: Bool = false
    ) {
        self.id = id
        self.text = text
        self.isCentered = isCentered
        self.imageSource = imageSource
        self.table = table
        self.titleLevel = titleLevel
        self.notes = notes
        self.scripts = scripts
        self.styles = styles
        self.listLevel = listLevel
        self.isRightToLeft = isRightToLeft
        self.links = links
        self.anchor = anchor
        self.isRightAligned = isRightAligned
        self.isInset = isInset
        self.isSource = isSource
        self.isVerse = isVerse
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decode(Int.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        isCentered = try container.decode(Bool.self, forKey: .isCentered)
        imageSource = try container.decodeIfPresent(String.self, forKey: .imageSource)
        table = try container.decodeIfPresent(BookTable.self, forKey: .table)
        titleLevel = try container.decodeIfPresent(Int.self, forKey: .titleLevel)
        // A chapter prepared before notes were read carries none, and is still good text.
        notes = try container.decodeIfPresent([ NoteMark ].self, forKey: .notes) ?? []
        // As with the notes: a chapter prepared before these were read carries none.
        scripts = try container.decodeIfPresent([ ScriptMark ].self, forKey: .scripts) ?? []
        styles = try container.decodeIfPresent([ StyleMark ].self, forKey: .styles) ?? []
        listLevel = try container.decodeIfPresent(Int.self, forKey: .listLevel)
        isRightToLeft = try container.decodeIfPresent(Bool.self, forKey: .isRightToLeft) ?? false
        links = try container.decodeIfPresent([ LinkMark ].self, forKey: .links) ?? []
        anchor = try container.decodeIfPresent(String.self, forKey: .anchor)
        isRightAligned = try container.decodeIfPresent(Bool.self, forKey: .isRightAligned) ?? false
        isInset = try container.decodeIfPresent(Bool.self, forKey: .isInset) ?? false
        isSource = try container.decodeIfPresent(Bool.self, forKey: .isSource) ?? false
        isVerse = try container.decodeIfPresent(Bool.self, forKey: .isVerse) ?? false
    }

    /// True where the block is drawn rather than set as text: a picture, or a table.
    public var isImage: Bool { imageSource != nil || table != nil }
}

/// A chapter as its markup gives it: the blocks to set, and the notes their text points at.
public struct ChapterMarkup: Sendable {
    public let paragraphs: [Paragraph]
    public let notes: [String: BookNote]

    public init(paragraphs: [Paragraph], notes: [String: BookNote]) {
        self.paragraphs = paragraphs
        self.notes = notes
    }
}

/// A stretch of the markup being read.
private typealias HTMLRange = Range<String.Index>

/// Turns the HTML a chapter arrives in into flat paragraphs a reader view can lay out.
///
/// Chapter bodies use a small, predictable subset — `<p>`, `<br>`, `<span>`, emphasis and the odd `<img>` —
/// so a targeted pass beats pulling in a full HTML stack, and it keeps the work off the main actor.
public enum BookHTML {
    /// What level of title a block is, or nothing where it is ordinary text.
    ///
    /// The markup says, and only the markup. A paragraph is centred for all sorts of reasons, so what
    /// one holds is never asked: a row of stars is a title because the book wrote it as one, not
    /// because of the characters in it.
    private static func titleLevel(inside attributes: String) -> Int? {
        guard attributes.contains("data-title") else { return nil }
        guard let found = attributes.range(of: "data-title=\"[1-6]\"", options: .regularExpression) else { return nil }

        return Int(attributes[found].suffix(2).prefix(1))
    }

    /// How deep in a list a block stands, or nothing where it is ordinary text.
    private static func listLevel(inside attributes: String) -> Int? {
        guard attributes.contains("data-list") else { return nil }
        guard let found = attributes.range(of: "data-list=\"[1-9]\"", options: .regularExpression) else { return nil }

        return Int(attributes[found].suffix(2).prefix(1))
    }

    /// What the book knows this block by, where something in it points here.
    private static func anchor(inside attributes: String) -> String? {
        guard
            attributes.contains("data-anchor"),
            let found = attributes.range(of: "data-anchor=\"[^\"]+\"", options: .regularExpression)
        else {
            return nil
        }

        let value = attributes[found].dropFirst("data-anchor=\"".count).dropLast()

        return value.isEmpty ? nil : String(value)
    }

    /// True where the block stands against the right edge.
    private static func isRightAligned(inside attributes: String) -> Bool {
        attributes.contains("text-align:right")
    }

    /// True where the block is held off both edges, as a passage quoted at length is.
    private static func isInset(inside attributes: String) -> Bool { attributes.contains("data-inset=\"1\"") }

    /// True where the block names whose words stand above it rather than adding to them.
    private static func isSource(inside attributes: String) -> Bool { attributes.contains("data-source=\"1\"") }

    /// A line the book set as verse, which the file said outright rather than it being guessed at.
    private static func isVerse(inside attributes: String) -> Bool { attributes.contains("data-verse=\"1\"") }

    /// True where the block says it is written from the right.
    private static func isRightToLeft(inside attributes: String) -> Bool { attributes.contains("dir=\"rtl\"") }

    /// Rewrites `<h1>`…`<h6>` as paragraphs carrying their level, so one walk reads the whole body.
    private static func levelling(_ html: String) -> String {
        var result = html.replacingOccurrences(
            of: "<h([1-6])(\\s[^>]*)?>",
            with: "<p data-title=\"$1\" style=\"text-align:center\"$2>",
            options: [ .regularExpression, .caseInsensitive ]
        )

        result = result.replacingOccurrences(
            of: "</h[1-6]\\s*>",
            with: "</p>",
            options: [ .regularExpression, .caseInsensitive ]
        )
        return result
    }

    /// A chapter's blocks alone, for text that carries no notes worth showing: an annotation, a blurb.
    public static func paragraphs(from html: String) -> [Paragraph] { chapter(from: html).paragraphs }

    private enum Block {
        case text(attributes: String, inner: String)
        case picture(String)
        case table(BookTable)
    }

    /// Walks the body once, taking paragraphs and pictures in the order they stand in it.
    private static func blocks(in html: String) -> [Block] {
        var blocks: [Block] = []
        var cursor = html.startIndex
        // Each is kept until the cursor passes it. Looked for afresh from every paragraph, a tag the rest
        // of the chapter doesn't have costs a read of the whole rest of it, once per paragraph.
        var paragraph = html.range(of: "<p", options: .caseInsensitive)
        var picture = html.range(of: "<img", options: .caseInsensitive)
        var table = html.range(of: "<table", options: .caseInsensitive)

        while cursor < html.endIndex {
            paragraph = next("<p", after: paragraph, from: cursor, in: html)
            picture = next("<img", after: picture, from: cursor, in: html)
            table = next("<table", after: table, from: cursor, in: html)

            if let table,
                    paragraph.map({ table.lowerBound < $0.lowerBound }) ?? true,
                    picture.map({ table.lowerBound < $0.lowerBound }) ?? true {
                let close = closingTag(of: "table", in: html, from: table.upperBound)
                let end = close?.upperBound ?? html.endIndex
                let read = Self.table(in: String(html[table.upperBound ..< (close?.lowerBound ?? end)]))

                if !read.rows.isEmpty { blocks.append(.table(read)) }

                cursor = end
                continue
            }

            // A picture standing on its own, where it comes before the next paragraph. One set inside a
            // paragraph is left to that paragraph.
            if let picture, paragraph.map({ picture.lowerBound < $0.lowerBound }) ?? true {
                guard let close = html.range(of: ">", range: picture.upperBound ..< html.endIndex) else { break }

                if let source = source(in: html[picture.upperBound ..< close.lowerBound]) {
                    blocks.append(.picture(source))
                }

                cursor = close.upperBound
                continue
            }

            guard
                let paragraph,
                let openEnd = html.range(of: ">", range: paragraph.upperBound ..< html.endIndex)
            else { break }

            let attributes = String(html[paragraph.upperBound ..< openEnd.lowerBound])
                .replacingOccurrences(of: " ", with: "")
                .lowercased()
            let closeRange = html.range(
                of: "</p>",
                options: .caseInsensitive,
                range: openEnd.upperBound ..< html.endIndex
            )
            let inner = String(html[openEnd.upperBound ..< (closeRange?.lowerBound ?? html.endIndex)])

            blocks.append(.text(attributes: attributes, inner: inner))
            // A picture set inside a paragraph stands under it rather than going the way of the rest
            // of the markup.
            blocks.append(contentsOf: pictures(in: inner))
            cursor = closeRange?.upperBound ?? html.endIndex
        }

        return blocks
    }

    /// The next `tag` from the cursor on: the one found before, while the cursor hasn't passed it.
    private static func next(
        _ tag: String,
        after found: HTMLRange?,
        from cursor: String.Index,
        in html: String
    ) -> HTMLRange? {
        guard let found, found.lowerBound < cursor else { return found }

        return html.range(of: tag, options: .caseInsensitive, range: cursor ..< html.endIndex)
    }

    private static func pictures(in fragment: String) -> [Block] {
        var blocks: [Block] = []
        var cursor = fragment.startIndex

        while let open = fragment.range(of: "<img", options: .caseInsensitive, range: cursor ..< fragment.endIndex) {
            guard let close = fragment.range(of: ">", range: open.upperBound ..< fragment.endIndex) else { break }

            if let source = source(in: fragment[open.upperBound ..< close.lowerBound]) {
                blocks.append(.picture(source))
            }

            cursor = close.upperBound
        }

        return blocks
    }

    /// The `src` of an `<img>`, taken from the tag's attributes.
    private static func source(in attributes: some StringProtocol) -> String? {
        guard let key = attributes.range(of: "src", options: .caseInsensitive) else { return nil }

        let rest = attributes[key.upperBound...].drop { $0 == " " || $0 == "=" }

        guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }

        let value = rest.dropFirst().prefix { $0 != quote }
        return value.isEmpty ? nil : decodeEntities(in: String(value))
    }

    // MARK: - Tables

    /// A table's rows, read out of everything between its opening tag and its closing one.
    ///
    /// A row counts as a heading where it stands in `<thead>` or holds nothing but `<th>` cells, and
    /// only while no ordinary row has come before it.
    private static func table(in markup: String) -> BookTable {
        var rows: [[BookTable.Cell]] = []
        var headerRows = 0
        var alignments: [BookTable.Alignment?] = []
        let bodyStart = markup.range(of: "</thead", options: .caseInsensitive)?.lowerBound
        var cursor = markup.startIndex

        while let open = markup.range(of: "<tr", options: .caseInsensitive, range: cursor ..< markup.endIndex) {
            let close = closingTag(of: "tr", in: markup, from: open.upperBound)
            let end = close?.upperBound ?? markup.endIndex
            let cells = self.cells(in: markup[open.upperBound ..< (close?.lowerBound ?? end)])

            cursor = end

            guard !cells.isEmpty else { continue }

            let inHead = bodyStart.map { open.lowerBound < $0 } ?? false

            if headerRows == rows.count, inHead || cells.allSatisfy(\.isHeading) { headerRows += 1 }

            for (column, cell) in cells.enumerated() {
                if column >= alignments.count { alignments.append(nil) }
                if alignments[column] == nil { alignments[column] = cell.alignment }
            }

            rows.append(cells.map(\.cell))
        }

        return BookTable(rows: rows, headerRows: headerRows, alignments: alignments.map { $0 ?? .leading })
    }

    private struct ReadCell {
        var cell: BookTable.Cell
        var isHeading: Bool
        var alignment: BookTable.Alignment?
    }

    private static func cells(in row: Substring) -> [ReadCell] {
        var cells: [ReadCell] = []
        var cursor = row.startIndex
        var scratch: [String: BookNote] = [:]

        while let open = row.range(
                of: "<t[dh]",
                options: [ .regularExpression, .caseInsensitive ],
                range: cursor ..< row.endIndex
            ),
                let openEnd = row.range(of: ">", range: open.upperBound ..< row.endIndex) {
            let name = row[open].lowercased().dropFirst()
            let closing = row.range(
                of: "</\(name)",
                options: .caseInsensitive,
                range: openEnd.upperBound ..< row.endIndex
            )
            let inner = String(row[openEnd.upperBound ..< (closing?.lowerBound ?? row.endIndex)])
                .replacingOccurrences(
                    of: "</p>\\s*<p[^>]*>",
                    with: "<br>",
                    options: [ .regularExpression, .caseInsensitive ]
                )
            let read = readingNotes(in: inner, paragraph: 0, notes: &scratch)
            let attributes = attributes(in: row[open.upperBound ..< openEnd.lowerBound])
            let aligned = (attributes["style"] ?? "").replacingOccurrences(of: " ", with: "").lowercased()

            cells.append(ReadCell(
                cell: BookTable.Cell(text: read.text, styles: read.styles),
                isHeading: name == "th",
                alignment: aligned.contains("text-align:right") || attributes["align"] == "right"
                    ? .trailing
                    : aligned.contains("text-align:center") || attributes["align"] == "center" ? .center : nil
            ))
            cursor =
                closing.flatMap { row.range(of: ">", range: $0.upperBound ..< row.endIndex)?.upperBound }
                ?? row.endIndex
        }

        return cells
    }

    private static func plainText(from fragment: String) -> String {
        var text = fragment

        // A line of its own inside the paragraph, which is what the book asked for. Not a newline:
        // that ends the paragraph as far as the typesetter is concerned.
        if text.contains("<") {
            text = text.replacingOccurrences(
                of: "<br\\s*/?>",
                with: String(lineSeparator),
                options: [ .regularExpression, .caseInsensitive ]
            )
            text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        }

        text = decodeEntities(in: text)
        if needsSpacing(text) {
            // HTML reads any run of these as one space. The non-breaking space is left alone, being the one
            // piece of white space the text means.
            text = text.replacingOccurrences(of: "[ \t\n\r\u{000B}\u{000C}]+", with: " ", options: .regularExpression)
            // A run of them is a publisher indenting a line, which is the page's business rather than the
            // text's. One on its own still binds the words either side of it and is left alone.
            text = text.replacingOccurrences(of: "[ \u{00A0}]{2,}", with: " ", options: .regularExpression)
            // A line the book broke itself starts where it starts: the space that ended the line before it
            // and whatever was used to indent the new one are the book's own setting, not its words.
            text = text.replacingOccurrences(
                of: "[ \u{00A0}]*\(lineSeparator)[ \u{00A0}]*",
                with: String(lineSeparator),
                options: .regularExpression
            )
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True where the text holds white space the page won't keep as it stands: anything but a lone space.
    private static func needsSpacing(_ text: String) -> Bool {
        var wasSpace = false

        for unit in text.utf16 {
            switch unit {
                case 0x09 ... 0x0D, 0x2028: return true
                case 0x20, 0xA0:
                    if wasSpace { return true }

                    wasSpace = true
                default: wasSpace = false
            }
        }

        return false
    }

    /// What a `<br>` becomes: a line of its own inside the paragraph. Kept in the text, since a
    /// reading position counts it, and drawn by nothing.
    public static let lineSeparator: Character = "\u{2028}"

    private static let entities = [
        "&nbsp;": "\u{00A0}",
        "&amp;": "&",
        "&lt;": "<",
        "&gt;": ">",
        "&quot;": "\"",
        "&apos;": "'",
        "&laquo;": "«",
        "&raquo;": "»",
        "&mdash;": "—",
        "&ndash;": "–",
        "&hellip;": "…",
        "&#39;": "'",
    ]

    private static func decodeEntities(in text: String) -> String {
        guard text.contains("&") else { return text }

        var result = text

        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }

        return result
    }

    /// A row of the marks that stand for a break in the scene, and nothing else.
    ///
    /// Centred wherever it is found: most of the service's books align it themselves, and the rest
    /// leave it in an ordinary justified paragraph, where it would otherwise sit at the margin.
    ///
    /// The asterism is here because a book that sets its breaks with one sets every one of them that
    /// way, so reading it as ordinary words puts a stray glyph on a line of its own a hundred times
    /// over.
    public static func isSceneBreak(_ text: String) -> Bool {
        var marks = 0

        for character in text where !character.isWhitespace {
            guard breakMarks.contains(character), marks < separatorMarks else { return false }

            marks += 1
        }

        return marks > 0
    }

    /// The marks a book parts its scenes with: a row of asterisks, or the asterism that means exactly
    /// this and nothing else.
    private static let breakMarks: Set<Character> = [ "*", "⁂" ]

    /// The longest row of marks read as a scene break rather than as text.
    private static let separatorMarks = 7

    // MARK: - The notes the text points at

    /// A chapter's blocks and the notes standing behind them.
    ///
    /// A note is an anchor into the chapter itself, `<a href="#n1">1</a>`, with the note's own words
    /// further down under `id="n1"`. Those words are lifted out and the block holding them dropped, so
    /// a note reads where it is referred to rather than as a stray paragraph at the foot of the
    /// chapter. An anchor carrying its note on a `title` attribute instead is read the same way, and so
    /// is a bare `[1]` with a later paragraph opening on the same `[1]`.
    ///
    /// The marker keeps exactly the characters the text gave it. A reading position is an offset into
    /// this text, so a renumbered marker would move the reader's place in every book on the device.
    public static func chapter(from html: String) -> ChapterMarkup {
        let html = linkingBracketNotes(in: levelling(html))
        let bodies = noteBodies(among: referencedIds(in: html), in: html)
        let body = removing(bodies.values.map(\.range), from: html)
        let blocks = blocks(in: body)
        var notes = bodies.compactMapValues { $0.text.isEmpty ? nil : BookNote(id: $0.id, marker: "", text: $0.text) }
        var result: [Paragraph] = []
        var index = 0

        for block in blocks {
            switch block {
                case let .picture(source):
                    result.append(Paragraph(id: index, text: "", isCentered: true, imageSource: source))
                    index += 1
                case let .table(table):
                    result.append(Paragraph(id: index, text: "", isCentered: true, table: table))
                    index += 1
                case let .text(attributes, inner):
                    let read = readingNotes(in: inner, paragraph: index, notes: &notes)

                    guard !read.text.isEmpty else { continue }

                    let centered =
                        attributes.contains("text-align:center")
                        || attributes.contains("text-align: center")
                        || isSceneBreak(read.text)

                    result.append(Paragraph(
                        id: index,
                        text: read.text,
                        isCentered: centered,
                        titleLevel: titleLevel(inside: attributes),
                        notes: read.marks,
                        scripts: read.scripts,
                        styles: read.styles,
                        listLevel: listLevel(inside: attributes),
                        isRightToLeft: isRightToLeft(inside: attributes),
                        links: read.links,
                        anchor: anchor(inside: attributes),
                        isRightAligned: isRightAligned(inside: attributes),
                        isInset: isInset(inside: attributes),
                        isSource: isSource(inside: attributes),
                        isVerse: isVerse(inside: attributes) || centered && isItalic(read.text, styles: read.styles)
                    ))
                    index += 1
            }
        }

        // A body with no paragraph markup at all still deserves to be readable.
        if blocks.isEmpty {
            let text = plainText(from: body)
            if !text.isEmpty { result = [ Paragraph(id: 0, text: text, isCentered: false) ] }
        }

        // A note nothing points at is not a note, and would otherwise be text the reader lost.
        let marked = Set(result.flatMap(\.notes).map(\.noteId))
        return ChapterMarkup(paragraphs: result, notes: notes.filter { marked.contains($0.key) })
    }

    /// What a marker is wrapped in while the text around it is being flattened.
    ///
    /// The flattening collapses white space and decodes entities, either of which moves a position, so
    /// the marker is fenced beforehand and its place read off afterwards. Private-use characters,
    /// because no book contains one and neither step touches them.
    private static let markerOpen: Character = "\u{E000}"
    private static let markerClose: Character = "\u{E001}"
    /// The same fencing for a link, which is a stretch of words rather than a marker beside them.
    private static let linkOpen: Character = "\u{E00A}"
    private static let linkClose: Character = "\u{E00B}"
    /// A stretch of a paragraph its markup sets apart, before the markup is gone.
    private enum Run: Hashable {
        case script(ScriptMark.Place)
        case emphasis(StyleMark.Emphasis)
    }

    /// The same trick for every stretch a paragraph sets apart: a pair of marks the tag stripper
    /// leaves alone, and the tags they stand in for.
    private struct Fence {
        let open: Character
        let close: Character
        let run: Run
        let tags: [String]
    }

    private static let fences: [Fence] = [
        Fence(open: "\u{E002}", close: "\u{E003}", run: .script(.below), tags: [ "sub" ]),
        Fence(open: "\u{E004}", close: "\u{E005}", run: .script(.above), tags: [ "sup" ]),
        Fence(open: "\u{E006}", close: "\u{E007}", run: .emphasis(.italic), tags: [ "em", "i", "cite", "dfn", "var" ]),
        Fence(open: "\u{E008}", close: "\u{E009}", run: .emphasis(.bold), tags: [ "strong", "b" ]),
    ]

    /// The stretches a paragraph sets apart, gathered as the fences are met.
    ///
    /// A stretch set apart inside another of its own kind closes once, at the outermost of the two, so
    /// each kind keeps how deep it stands as well as where it opened.
    private struct Runs {
        private var opened: [Run: (start: Int, depth: Int)] = [:]

        private(set) var scripts: [ScriptMark] = []
        private(set) var styles: [StyleMark] = []

        /// Takes a character as a fence, where it is one. Reports whether it was, since a fence is
        /// bookkeeping rather than a character the page draws.
        mutating func took(_ character: Character, at length: Int) -> Bool {
            if let fence = fences.first(where: { $0.open == character }) {
                let held = opened[fence.run]

                opened[fence.run] = (held?.start ?? length, (held?.depth ?? 0) + 1)
                return true
            }

            guard let fence = fences.first(where: { $0.close == character }) else { return false }
            guard let held = opened[fence.run] else { return true }
            guard
                held.depth <= 1
            else {
                opened[fence.run] = (held.start, held.depth - 1)
                return true
            }

            opened[fence.run] = nil
            close(fence.run, from: held.start, to: length)
            return true
        }

        private mutating func close(_ run: Run, from start: Int, to length: Int) {
            guard length > start else { return }

            switch run {
                case let .script(place):
                    scripts.append(ScriptMark(location: start, length: length - start, place: place))
                case let .emphasis(emphasis):
                    styles.append(StyleMark(location: start, length: length - start, emphasis: emphasis))
            }
        }
    }

    private struct ReadText {
        var text: String
        var marks: [NoteMark]
        var scripts: [ScriptMark] = []
        var styles: [StyleMark] = []
        var links: [LinkMark] = []
    }

    /// One paragraph's text, with the note markers in it found and placed.
    private static func readingNotes(
        in fragment: String,
        paragraph: Int,
        notes: inout [String: BookNote]
    ) -> ReadText {
        let fragment = fencing(in: fragment)
        var fenced = ""
        var ids: [String] = []
        var targets: [String] = []
        var cursor = fragment.startIndex

        while fragment.contains("<"), let anchor = anchor(in: fragment, from: cursor) {
            fenced += fragment[cursor ..< anchor.range.lowerBound]
            cursor = anchor.range.upperBound

            // An anchor pointing at a note the chapter carries, or carrying its own words. Anything
            // else is an ordinary link and goes the way of the rest of the markup.
            var id: String?

            if let target = anchor.target, notes[target] != nil {
                id = target
            } else if let inline = anchor.inlineText {
                let synthetic = "inline:\(paragraph):\(ids.count)"
                notes[synthetic] = BookNote(id: synthetic, marker: "", text: inline)
                id = synthetic
            }

            guard
                let id
            else {
                // Pointing somewhere in the book that is not a note: a link, which the reader follows.
                if let target = anchor.target, !anchor.inner.isEmpty {
                    targets.append(target)
                    fenced += String(linkOpen) + anchor.inner + String(linkClose)
                } else {
                    fenced += fragment[anchor.range]
                }

                continue
            }

            ids.append(id)
            fenced += String(markerOpen) + anchor.inner + String(markerClose)
        }

        fenced += fragment[cursor...]

        let flattened = plainText(from: fenced)

        guard
            !ids.isEmpty || !targets.isEmpty || flattened.utf16.contains(where: fenceUnits.contains)
        else { return ReadText(text: flattened, marks: []) }

        return placing(ids, targets: targets, in: flattened, notes: &notes)
    }

    /// Every fence is one UTF-16 unit, in a row of the private-use block.
    private static let fenceUnits: ClosedRange<UInt16> = 0xE002 ... 0xE009

    /// Fences every stretch a paragraph sets apart before the markup is flattened, so where each one
    /// stood is still known afterwards. The fences are private-use characters, which the tag stripper
    /// has no opinion about.
    private static func fencing(in fragment: String) -> String {
        guard fragment.contains("<") else { return fragment }

        var result = fragment

        for fence in fences {
            for name in fence.tags {
                result = result.replacingOccurrences(
                    of: "<\(name)(\\s[^>]*)?>",
                    with: String(fence.open),
                    options: [ .regularExpression, .caseInsensitive ]
                )
                result = result.replacingOccurrences(
                    of: "</\(name)\\s*>",
                    with: String(fence.close),
                    options: [ .regularExpression, .caseInsensitive ]
                )
            }
        }

        return result
    }

    /// The places a paragraph points at, gathered as its fences are met.
    ///
    /// The targets were collected in the order their links were read, so each close takes the next one.
    private struct Links {
        private let targets: [String]
        private var start: Int?
        private var index = 0

        private(set) var marks: [LinkMark] = []

        init(_ targets: [String]) { self.targets = targets }

        mutating func opened(at length: Int) { start = length }

        mutating func closed(at length: Int) {
            defer { index += 1 }

            guard let from = start, index < targets.count, length > from else { return }

            marks.append(LinkMark(location: from, length: length - from, target: targets[index]))
            start = nil
        }
    }

    /// Reads the fenced markers back out of the flattened text, and records where each one landed.
    private static func placing(
        _ ids: [String],
        targets: [String],
        in text: String,
        notes: inout [String: BookNote]
    ) -> ReadText {
        var result = ""
        var marks: [NoteMark] = []
        var links = Links(targets)
        var runs = Runs()
        var length = 0
        var start: Int?
        var marker = ""
        var index = 0

        for character in text {
            switch character {
                case markerOpen:
                    start = length
                    marker = ""
                case markerClose:
                    defer { index += 1 }

                    guard let from = start, index < ids.count, length > from else { break }

                    let id = ids[index]

                    marks.append(NoteMark(location: from, length: length - from, noteId: id))
                    // The marker is what names the note where it is shown, and it is only known here.
                    if let note = notes[id] {
                        notes[id] = BookNote(id: id, marker: marker, text: withoutLeading(marker, in: note.text))
                    }

                    start = nil
                case linkOpen:
                    links.opened(at: length)
                case linkClose:
                    links.closed(at: length)
                default:
                    guard !runs.took(character, at: length) else { continue }

                    result.append(character)
                    length += character.utf16.count
                    if start != nil { marker.append(character) }
            }
        }

        return ReadText(text: result, marks: marks, scripts: runs.scripts, styles: runs.styles, links: links.marks)
    }

    /// A note that opens by repeating its own figure, with that figure taken off.
    ///
    /// The figure is how the note is named where it is shown, so leaving it at the head of the words
    /// as well reads as though it were the note's first word. Only an exact repeat goes: a note that
    /// happens to begin with some other number keeps it.
    private static func withoutLeading(_ marker: String, in text: String) -> String {
        // The marker as the text writes it, brackets and all, before its bare figure: a note opening
        // "[2] …" repeats the whole marker rather than the number inside it.
        let opening = text.hasPrefix(marker) ? marker : marker.filter(\.isNumber)

        guard !opening.isEmpty, text.hasPrefix(opening) else { return text }

        let rest = text.dropFirst(opening.count).drop { $0.isWhitespace || $0 == "." || $0 == ")" || $0 == "]" }

        return rest.isEmpty ? text : String(rest)
    }

    private struct Anchor {
        var range: Range<String.Index>
        var inner: String
        /// The `#id` the anchor points at, less the hash.
        var target: String?
        /// The note's words, where the anchor carries them itself.
        var inlineText: String?
    }

    /// The next `<a>…</a>` at or after `cursor`, whole.
    private static func anchor(in fragment: String, from cursor: String.Index) -> Anchor? {
        var searching = cursor

        while let open = fragment.range(of: "<a", options: .caseInsensitive, range: searching ..< fragment.endIndex) {
            searching = open.upperBound

            // `<a` opens an anchor only where the tag name ends there; `<abbr` is not one.
            guard
                let next = fragment[open.upperBound...].first,
                next.isWhitespace || next == ">" || next == "/"
            else { continue }
            guard
                let openEnd = fragment.range(of: ">", range: open.upperBound ..< fragment.endIndex),
                let close = fragment.range(
                    of: "</a>",
                    options: .caseInsensitive,
                    range: openEnd.upperBound ..< fragment.endIndex
                )
            else { return nil }

            let attributes = attributes(in: fragment[open.upperBound ..< openEnd.lowerBound])
            let href = attributes["href"] ?? attributes["l:href"] ?? attributes["xlink:href"]
            let inline = attributes["title"] ?? attributes["data-note"] ?? attributes["data-title"]

            return Anchor(
                range: open.lowerBound ..< close.upperBound,
                inner: String(fragment[openEnd.upperBound ..< close.lowerBound]),
                target: href.flatMap { $0.hasPrefix("#") ? String($0.dropFirst()) : nil },
                inlineText: inline.map(decodeEntities).flatMap { $0.isEmpty ? nil : $0 }
            )
        }

        return nil
    }

    /// A tag's attributes, by lowercased name. Values keep their case, being text rather than markup.
    private static func attributes(in markup: some StringProtocol) -> [String: String] {
        var result: [String: String] = [:]
        var cursor = markup.startIndex

        while let equals = markup[cursor...].firstIndex(of: "=") {
            let name = markup[cursor ..< equals].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let rest = markup[markup.index(after: equals)...].drop { $0.isWhitespace }

            guard let quote = rest.first else { break }

            if quote == "\"" || quote == "'" {
                let value = rest.dropFirst().prefix { $0 != quote }
                result[name] = decodeEntities(in: String(value))
                cursor =
                    markup.index(rest.startIndex, offsetBy: value.count + 2, limitedBy: markup.endIndex)
                    ?? markup.endIndex
            } else {
                let value = rest.prefix { !$0.isWhitespace }
                result[name] = decodeEntities(in: String(value))
                cursor = value.endIndex
            }

            if cursor >= markup.endIndex { break }
        }

        return result
    }

    /// A paragraph that opens on a bracketed number, with nothing but markup before it.
    private static let bracketNote = try! NSRegularExpression(pattern: #"<p\b([^>]*)>((?:\s|<[^>]+>)*)\[(\d{1,3})\]"#)
    private static let bracketMark = try! NSRegularExpression(pattern: #"\[(\d{1,3})\]"#)

    /// Links a hand-typed `[1]` to the later paragraph that opens on the same `[1]`, the shape an anchor
    /// and its note would have had. A chapter that links its notes already is left as it is.
    private static func linkingBracketNotes(in html: String) -> String {
        guard html.contains("["), !html.contains("href=\"#") else { return html }

        let text = html as NSString
        let whole = NSRange(location: 0, length: text.length)
        var notes: [String: NSTextCheckingResult] = [:]

        for found in bracketNote.matches(in: html, range: whole) {
            let number = text.substring(with: found.range(at: 3))

            if notes[number] == nil, !text.substring(with: found.range(at: 1)).contains("id=") { notes[number] = found }
        }

        guard !notes.isEmpty else { return html }

        let leading = Set(notes.values.map { NSMaxRange($0.range) })
        // Each edit replaces a range; applied from the end so the earlier ranges still hold.
        var edits: [(range: NSRange, text: String)] = []

        for (number, note) in notes {
            let id = "bracket-note-\(number)"
            let marks = bracketMark.matches(in: html, range: NSRange(location: 0, length: note.range.location))
                .filter { text.substring(with: $0.range(at: 1)) == number && !leading.contains(NSMaxRange($0.range)) }

            guard !marks.isEmpty else { continue }

            for mark in marks {
                edits.append((mark.range, "<a href=\"#\(id)\">\(text.substring(with: mark.range))</a>"))
            }

            let opening =
                "<p id=\"\(id)\"\(text.substring(with: note.range(at: 1)))>\(text.substring(with: note.range(at: 2)))"

            edits.append((note.range, opening))
        }

        let result = NSMutableString(string: html)

        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: edit.range, with: edit.text)
        }

        return result as String
    }

    /// Whether italics run over the whole of `text`, which is how a book without verse markup writes a
    /// line of a poem when it centres it as well.
    private static func isItalic(_ text: String, styles: [StyleMark]) -> Bool {
        let length = (text as NSString).length

        guard length > 0, !isSceneBreak(text) else { return false }

        var covered = 0

        for mark in styles.filter({ $0.emphasis == .italic }).sorted(by: { $0.location < $1.location }) {
            guard mark.location <= covered else { return false }

            covered = max(covered, mark.location + mark.length)
        }

        return covered >= length
    }

    /// Whether `text` holds punctuation and symbols and nothing else to read.
    public static func isMarksOnly(_ text: String) -> Bool {
        let marks = CharacterSet.punctuationCharacters.union(.symbols)
        // The binder ties marks together with joiners, which print nothing.
        let scalars = text.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && $0.properties.generalCategory != .format
        }

        return !scalars.isEmpty && scalars.allSatisfy(marks.contains)
    }

    /// Every `#id` the chapter's anchors point at.
    private static func referencedIds(in html: String) -> Set<String> {
        var result: Set<String> = []
        var cursor = html.startIndex

        while let anchor = anchor(in: html, from: cursor) {
            cursor = anchor.range.upperBound

            if let target = anchor.target { result.insert(target) }
        }

        return result
    }

    private struct NoteBody {
        var id: String
        var text: String
        var range: Range<String.Index>
    }

    /// The element behind each referenced id, and the words in it.
    private static func noteBodies(among ids: Set<String>, in html: String) -> [String: NoteBody] {
        var result: [String: NoteBody] = [:]

        for id in ids {
            guard let element = element(withId: id, in: html) else { continue }

            result[id] = NoteBody(
                id: id,
                text: plainText(from: withoutLeadingAnchor(element.inner)),
                range: element.range
            )
        }

        return result
    }

    /// A note usually opens with its own marker as a link back to the text. That is navigation rather
    /// than the note, and there is nowhere to go back to from a popup.
    private static func withoutLeadingAnchor(_ inner: String) -> String {
        let start = inner.drop { $0.isWhitespace }

        guard start.hasPrefix("<a"), let anchor = anchor(in: inner, from: inner.startIndex) else { return inner }

        return String(inner[anchor.range.upperBound...])
    }

    /// The element carrying an id, from its opening bracket through its closing tag.
    private static func element(withId id: String, in html: String) -> (inner: String, range: Range<String.Index>)? {
        let escaped = NSRegularExpression.escapedPattern(for: id)
        let pattern = "<([a-zA-Z][a-zA-Z0-9]*)\\b[^>]*\\bid\\s*=\\s*[\"']\(escaped)[\"'][^>]*>"

        guard
            let match = html.range(of: pattern, options: [ .regularExpression, .caseInsensitive ]),
            let name = tagName(at: match, in: html)
        else { return nil }
        guard let close = closingTag(of: name, in: html, from: match.upperBound) else { return nil }

        return (String(html[match.upperBound ..< close.lowerBound]), match.lowerBound ..< close.upperBound)
    }

    private static func tagName(at opening: Range<String.Index>, in html: String) -> String? {
        let name = html[html.index(after: opening.lowerBound) ..< opening.upperBound]
            .prefix { $0.isLetter || $0.isNumber }

        return name.isEmpty ? nil : String(name).lowercased()
    }

    /// The closing tag that matches an already-open one, stepping over any of the same name inside it.
    private static func closingTag(of name: String, in html: String, from cursor: String.Index) -> HTMLRange? {
        var depth = 0
        var searching = cursor

        while searching < html.endIndex {
            let opening = html.range(of: "<\(name)", options: .caseInsensitive, range: searching ..< html.endIndex)
            let closing = html.range(of: "</\(name)", options: .caseInsensitive, range: searching ..< html.endIndex)

            guard let closing else { return nil }

            if let opening, opening.lowerBound < closing.lowerBound {
                depth += 1
                searching = opening.upperBound
                continue
            }

            guard
                depth > 0
            else {
                let stop = html.range(of: ">", range: closing.upperBound ..< html.endIndex)
                return closing.lowerBound ..< (stop?.upperBound ?? html.endIndex)
            }

            depth -= 1
            searching = closing.upperBound
        }

        return nil
    }

    /// Cuts the note bodies out of the chapter, back to front so the ranges hold.
    private static func removing(_ ranges: some Sequence<Range<String.Index>>, from html: String) -> String {
        var result = html

        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            result.replaceSubrange(range, with: "")
        }

        return result
    }
}
