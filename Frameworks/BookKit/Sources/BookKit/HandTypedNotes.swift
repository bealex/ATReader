//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation

/// Hand-typed notes: a mark in the text and a later paragraph opening on the same mark.
///
/// The mark is `[1]`, `{1}`, one to three stars or a superscript number. Its note stands either right
/// after the paragraph holding it, with only other notes between, or in a block of notes closing the
/// chapter. Such a block may run over unmarked paragraphs, which continue the note above them, and a
/// row of marks just before it goes with it. Both are rewritten as anchors and the blocks they point
/// at, so the rest of ``BookHTML`` reads them like any other note.
enum HandTypedNotes {
    static func linking(in html: String) -> String {
        guard !html.contains("href=\"#") else { return html }

        let text = html as NSString
        let paragraphs = paragraphElement.matches(in: html, range: NSRange(location: 0, length: text.length))
            .map { Block(match: $0, in: text) }

        guard paragraphs.contains(where: { $0.mark != nil }) else { return html }

        var claimed: Set<Int> = []
        var edits: [(range: NSRange, text: String)] = []
        var linked: Set<Int> = []
        var number = 0

        func link(note index: Int, to marks: [NSRange], through last: Int? = nil) {
            number += 1
            let id = "hand-note-\(number)"
            let note = paragraphs[index]

            for mark in marks {
                claimed.insert(mark.location)
                edits.append((mark, "<a href=\"#\(id)\">\(text.substring(with: mark))</a>"))
            }

            var inner = note.inner.replacingCharacters(in: note.mark!.range, with: "")
            var range = note.range
            if let last, last > index {
                inner += paragraphs[(index + 1) ... last].map { "<br>" + $0.inner }.joined()
                range = NSUnionRange(note.range, paragraphs[last].range)
            }

            edits.append((range, "<p id=\"\(id)\"\(note.attributes)>\(inner)</p>"))
            linked.insert(index)
        }

        // Notes after the page: back over any notes before it to the paragraph holding the mark.
        for (index, paragraph) in paragraphs.enumerated() {
            guard let mark = paragraph.mark else { continue }

            var holder = index - 1
            while holder >= 0, paragraphs[holder].mark != nil { holder -= 1 }

            guard holder >= 0 else { continue }

            let found = occurrences(of: mark.text, in: paragraphs[holder], of: text).filter {
                !claimed.contains($0.location)
            }

            if let last = found.last { link(note: index, to: [ last ]) }
        }

        // Notes closing the chapter: the first note from which every paragraph to the end is a note, or,
        // after a row of marks, a note or a paragraph continuing one.
        let separated = { (index: Int) in index > 0 && BookHTML.isMarksOnly(paragraphs[index - 1].text) }
        let opening = paragraphs.indices.first { index in
            guard paragraphs[index].mark != nil, !linked.contains(index) else { return false }

            return separated(index) || paragraphs[index...].allSatisfy { $0.mark != nil }
        }

        if let opening {
            let ends = paragraphs.indices.filter { $0 >= opening && paragraphs[$0].mark != nil } + [ paragraphs.count ]
            var any = false

            for (start, next) in zip(ends, ends.dropFirst()) where !linked.contains(start) {
                let mark = paragraphs[start].mark!.text
                let before = paragraphs[..<opening].flatMap { occurrences(of: mark, in: $0, of: text) }
                    .filter { !claimed.contains($0.location) }
                let marks = mark.first == "[" || mark.first == "{" ? before : Array(before.prefix(1))

                guard !marks.isEmpty else { continue }

                link(note: start, to: marks, through: next - 1)
                any = true
            }

            if any, separated(opening) { edits.append((paragraphs[opening - 1].range, "")) }
        }

        let result = NSMutableString(string: html)
        // Applied from the end, so the ranges before each edit still hold.
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: edit.range, with: edit.text)
        }

        return result as String
    }

    // MARK: - Paragraphs and marks

    private struct Block {
        let range: NSRange
        let attributes: String
        let inner: String
        let innerStart: Int
        let text: String
        /// The mark the paragraph opens on, as a range in `inner`.
        let mark: (text: String, range: Range<String.Index>)?

        init(match: NSTextCheckingResult, in html: NSString) {
            range = match.range
            attributes = html.substring(with: match.range(at: 1))
            inner = html.substring(with: match.range(at: 2))
            innerStart = match.range(at: 2).location
            text = inner.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let whole = NSRange(location: 0, length: (inner as NSString).length)
            if !attributes.contains("id="), let found = openingMark.firstMatch(in: inner, range: whole),
                    let range = Range(found.range(at: 1), in: inner) {
                mark = (String(inner[range]), range)
            } else {
                mark = nil
            }
        }
    }

    /// Where `mark` stands in a paragraph's text, as ranges in the whole chapter.
    private static func occurrences(of mark: String, in block: Block, of html: NSString) -> [NSRange] {
        let escaped = NSRegularExpression.escapedPattern(for: mark)
        let pattern =
            switch mark.first {
                // A star after a word and before none, so `ж*пу` and `(1–6)*Сила` stay text.
                case "*": #"(?<=[^\s*])"# + escaped + #"(?![*\p{L}\p{N}])"#
                case "[", "{": escaped
                default: #"(?<![¹²³⁴⁵⁶⁷⁸⁹⁰])"# + escaped + #"(?![¹²³⁴⁵⁶⁷⁸⁹⁰])"#
            }
        let regex = try! NSRegularExpression(pattern: pattern)
        let inner = block.inner as NSString
        let skipped = block.mark.map { NSRange($0.range, in: block.inner) }

        return regex.matches(in: block.inner, range: NSRange(location: 0, length: inner.length))
            .map(\.range)
            .filter { range in skipped.map { NSIntersectionRange($0, range).length == 0 } ?? true }
            .filter { !isInsideTag($0, in: inner) }
            .map { NSRange(location: block.innerStart + $0.location, length: $0.length) }
    }

    private static func isInsideTag(_ range: NSRange, in inner: NSString) -> Bool {
        let before = inner.substring(to: range.location)
        guard let open = before.range(of: "<", options: .backwards) else { return false }

        return before.range(of: ">", options: .backwards).map { $0.lowerBound < open.lowerBound } ?? true
    }

    private static let paragraphElement = try! NSRegularExpression(
        pattern: #"<p\b([^>]*)>(.*?)</p>"#,
        options: [ .dotMatchesLineSeparators, .caseInsensitive ]
    )
    /// A mark with nothing but markup before it and words after it.
    private static let openingMark = try! NSRegularExpression(
        pattern:
            #"^(?:\s|<[^>]+>)*(\[\d{1,3}\]|\{\d{1,3}\}|\*{1,3}|[¹²³⁴⁵⁶⁷⁸⁹⁰]{1,3})(?=(?:\s|&nbsp;|<[^>]+>)*[^\s<*&])"#
    )
}
