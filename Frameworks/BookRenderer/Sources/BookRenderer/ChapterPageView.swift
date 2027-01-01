//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import SwiftUI
import UIKit

/// Draws one chapter's share of a page.
///
/// The page holds lines the chapter has already composed and cut, so a turn draws what was measured
/// and a page can never show something the cutting didn't.
public struct ChapterPageView: UIViewRepresentable {
    public let layout: ChapterLayout
    public let page: ChapterLayout.Page

    public init(layout: ChapterLayout, page: ChapterLayout.Page) {
        self.layout = layout
        self.page = page
    }

    public func makeUIView(context: Context) -> PageView {
        let view = PageView()
        view.backgroundColor = .clear
        view.isOpaque = false
        return view
    }

    public func updateUIView(_ view: PageView, context: Context) {
        view.apply(layout: layout, page: page)
    }

    public final class PageView: UIView {
        private var layout: ChapterLayout?
        private var page: ChapterLayout.Page?
        private var palette: PagePalette?
        private var drawnSize: CGSize = .zero
        /// The page's text for VoiceOver, gathered when first asked for: most pages are never read out.
        private var spokenText: String?

        /// - Parameter palette: the colours to draw in, or nil for the ones the chapter was set with.
        public func apply(layout: ChapterLayout, page: ChapterLayout.Page, palette: PagePalette? = nil) {
            guard
                layout !== self.layout || page != self.page
            else {
                if palette != self.palette {
                    self.palette = palette
                    setNeedsDisplay()
                }

                return
            }

            self.layout = layout
            self.page = page
            self.palette = palette
            spokenText = nil
            isAccessibilityElement = true
            accessibilityTraits = .staticText
            accessibilityIdentifier = "reader.pageText"
            setNeedsDisplay()
        }

        override public var accessibilityLabel: String? {
            get {
                if spokenText == nil, let layout, let page { spokenText = layout.pageText(page) }

                return spokenText
            }
            set { spokenText = newValue }
        }

        override public func layoutSubviews() {
            super.layoutSubviews()

            guard bounds.size != drawnSize else { return }

            drawnSize = bounds.size
            setNeedsDisplay()
        }

        override public func draw(_ rect: CGRect) {
            guard let layout, let page else { return }

            layout.draw(page, palette: palette)
        }
    }
}
