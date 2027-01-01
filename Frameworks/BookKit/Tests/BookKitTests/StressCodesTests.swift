//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import Foundation
import Testing

struct StressCodesTests {
    @Test
    func aCodedVowelTakesAnAcute() {
        let chapter = BookHTML.chapter(from: "<p>Кило временн&lt;W0&gt;а&lt;D&gt;я лима.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "Кило временна\u{0301}я лима." ])
    }

    @Test
    func aCodedStretchIsSetInItalics() {
        #expect(StressCodes.readable("<p>&lt;W1&gt;лет десять&lt;D&gt; кило</p>") == "<p><em>лет десять</em> кило</p>")
    }

    @Test
    func anAccentSetApartOnItsOwnStaysOnItsLetter() {
        let chapter = BookHTML.chapter(from: "<p>Кило са<em>\u{0301}</em>мого лима.</p>")

        #expect(chapter.paragraphs.map(\.text) == [ "Кило са\u{0301}мого лима." ])
        #expect(!chapter.paragraphs[0].text.unicodeScalars.contains { (0xE000 ... 0xF8FF).contains($0.value) })
    }
}
