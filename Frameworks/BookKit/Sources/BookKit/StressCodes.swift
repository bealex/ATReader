//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation

/// A converter's stress codes, `<W0>а<D>`, read as the stress they mark.
///
/// One vowel inside the codes takes an acute over it, `временн<W0>а<D>я` reading `временна́я`; anything
/// longer is a stretch the book stressed and is set in italics.
public enum StressCodes {
    public static func readable(_ html: String) -> String {
        guard html.contains("&lt;W") else { return html }

        let pattern = /&lt;W\d&gt;(.+?)&lt;D&gt;/

        return html.replacing(pattern) { match in
            let stressed = String(match.output.1)

            guard
                stressed.count == 1,
                let letter = stressed.first,
                vowels.contains(letter)
            else {
                return "<em>\(stressed)</em>"
            }

            return "\(letter)\u{0301}"
        }
    }

    private static let vowels = Set("аеёиоуыэюяАЕЁИОУЫЭЮЯaeiouyAEIOUY")
}
