//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import Foundation
import Testing

struct SymbolFontTests {
    @Test
    func aSymbolFontBulletAndDashReadAsTheirOwnCharacters() {
        let chapter = BookHTML.chapter(from: "<p>\u{F0B7} Kilo.</p><p>\u{F0BE} Lima, \u{F0BE} said mike.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "• Kilo.", "— Lima, — said mike." ])
    }

    @Test
    func greekAndMathsFromTheSymbolFontKeepTheirLength() {
        let text = "\u{F061} \u{F0B3} \u{F0A5}"
        let readable = SymbolFont.readable(text)

        #expect(readable == "α ≥ ∞")
        #expect((readable as NSString).length == (text as NSString).length)
    }

    @Test
    func aPlaceTheFontDrawsNothingForStaysAsItIs() {
        #expect(SymbolFont.readable("\u{F0E6}") == "\u{F0E6}")
        #expect(SymbolFont.readable("Kilo \u{E000}") == "Kilo \u{E000}")
    }
}
