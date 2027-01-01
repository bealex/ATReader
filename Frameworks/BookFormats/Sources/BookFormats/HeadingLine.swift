//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation

/// What a line set apart in the text says about itself as a heading.
///
/// "Глава 2", "Эпилог." and "Глава 1. Отщепенец" number or name a division; "Часть тела" opens with
/// the same word and doesn't.
enum HeadingLine {
    case none
    /// A division's number alone, which a name in the next line may finish.
    case number
    /// A number with its name, or a division that needs no number.
    case whole

    init(_ line: String) {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)

        guard
            line.count <= Self.longest,
            let first = words.first,
            Self.partWords.contains(Self.bare(first).lowercased())
        else {
            self = .none
            return
        }

        let numbered = words.count > 1 && Self.isNumber(Self.bare(words[1]))
        let named = words.count > (numbered ? 2 : 1)

        switch (numbered, named) {
            case (true, false): self = .number
            case (true, true): self = .whole
            // Only a separator makes a name of what follows a bare part word.
            case (false, true): self = Self.separators.contains(first.last ?? " ") ? .whole : .none
            case (false, false): self = Self.standsAlone.contains(Self.bare(first).lowercased()) ? .whole : .none
        }
    }

    /// True where a line can finish a heading that gave only its number: short, and not a sentence.
    static func canName(_ line: String) -> Bool {
        guard let first = line.first, let last = line.last, line.count <= longest else { return false }

        return !"—–-".contains(first) && !".,!?…:;".contains(last)
    }

    private static let longest = 80
    private static let separators: Set<Character> = [ ".", ":", ";", "—", "–", "-" ]

    private static func bare(_ word: String) -> String {
        word.trimmingCharacters(in: CharacterSet(charactersIn: ".:;,—–-)|"))
    }

    private static func isNumber(_ word: String) -> Bool {
        guard !word.isEmpty else { return false }

        return word.allSatisfy(\.isNumber) || word.uppercased().allSatisfy { "IVXLC".contains($0) }
    }

    private static let partWords: Set<String> = [
        "глава", "часть", "том", "книга", "раздел", "пролог", "эпилог", "интерлюдия", "интермедия", "действие",
        "эпизод", "приложение", "chapter", "part", "book", "volume", "section", "prologue", "epilogue",
        "interlude", "episode", "appendix",
    ]

    /// The divisions a book has one of, which name themselves without a number.
    private static let standsAlone: Set<String> = [
        "пролог", "эпилог", "интерлюдия", "интермедия", "prologue", "epilogue", "interlude",
    ]
}
