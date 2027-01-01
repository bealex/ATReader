//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookRenderer
import DesignSystem
import SwiftUI

extension ReaderScreen {
    /// What the page and the controls standing over it both read: how the window is divided, whether
    /// the controls are up, and whatever stands over the page.
    @Observable @MainActor
    final class Stage {
        let settings: ReaderSettings

        /// The window's size, which is what the page is set against whatever chrome is on screen.
        var sheetSize: CGSize = .zero

        /// The device's own bands as a page takes them, leaving out the column a vertical bar stands in.
        var safeArea = EdgeInsets()

        /// Where the system stands its own bar, and so where the controls stand.
        var band: DeviceBand = .top

        /// A page fills the screen, and the controls are a tap in the middle away.
        var isChromeHidden = true

        /// The device's hinge stands part way open.
        var isHalfOpen = false

        /// The device folds, which puts its status at the top right when its bar runs across the top.
        ///
        /// Remembered from the last hinge the device reported: the first report reaches a reader a moment
        /// after it opens, and a page set without it moves once it lands.
        var hasHinge = UserDefaults.standard.bool(forKey: Stage.hingeKey) {
            didSet { UserDefaults.standard.set(hasHinge, forKey: Self.hingeKey) }
        }

        private static let hingeKey = "device.hasHinge"

        /// True where the status stands in a corner of a band across the top rather than filling it.
        var keepsStatusInACorner: Bool { hasHinge && !band.isDownASide }

        /// The insets the page is set against. Where the status keeps to a corner, the head line stands
        /// level with it rather than under the whole band, which the rest of the band leaves empty.
        private var pageInsets: EdgeInsets {
            guard keepsStatusInACorner else { return safeArea }

            let band = ChapterLayout.Context(
                style: settings.layoutStyle(on: screen),
                margins: margins,
                pageSize: sheetSize,
                safeArea: safeArea
            ).runningHeadBand
            var insets = safeArea

            insets.top = min(insets.top, statusMiddle - band / 2)
            return insets
        }

        /// Where the system lets a bar across the top stand beside its status: how far down its middle is,
        /// and how far in from the right edge it stops, which moves with whatever the status shows.
        var topBar: (middle: CGFloat, trailing: CGFloat)?

        /// How far down the status column on the band's side reaches, where the system says.
        var statusFoot: CGFloat?

        /// How far down the status's middle stands, and how far in from the right edge it reaches.
        var statusMiddle: CGFloat { topBar?.middle ?? Self.statusMiddle }
        var statusReach: CGFloat { topBar?.trailing ?? Self.statusReach }

        /// The same on a system that doesn't say, measured off the open Duo's status.
        private static let statusMiddle: CGFloat = 46
        private static let statusReach: CGFloat = 119

        /// Held as an open book: on its side with the hinge part way open, a page either side of the fold.
        var readsAsABook: Bool { (isHalfOpen || Self.posesAsABook) && sheetSize.width > sheetSize.height }

        #if DEBUG
            /// `-at-reads-as-a-book YES` stands any wide window in for one held half open.
            private static let posesAsABook = UserDefaults.standard.bool(forKey: "at-reads-as-a-book")
        #else
            private static let posesAsABook = false
        #endif

        /// True while the way back is on its way out.
        var fading = false

        /// The note a marker was tapped for, with where that marker stands.
        var note: Model.TappedNote?

        /// A table opened whole from its picture on the page.
        var table: Model.ShownTable?

        /// Text picked off the page, once the finger has come up and there is something to offer.
        var picked: Model.PickedText?

        var lookedUp: LookedUpTerm?
        var isSearching = false
        var query = ""
        var isShowingSettings = false
        var isShowingContents = false
        /// True while the marks standing on the page are listed, which only several of them do.
        var isShowingBookmarks = false
        var isTranslating = false
        var translating = ""

        #if DEBUG
            var report: SharedFile?
        #endif

        /// Where the controls take touches, in the window's space; everywhere else belongs to the page.
        @ObservationIgnored
        var touchAreas: [String: CGRect] = [:]

        init(settings: ReaderSettings) {
            self.settings = settings
        }

        /// True while something of the reader's own stands over the page, so a finger held on it does
        /// not go on choosing words underneath.
        var isPageCovered: Bool {
            #if DEBUG
                if report != nil { return true }
            #endif

            return isShowingContents || isShowingBookmarks || isShowingSettings || lookedUp != nil || isTranslating
                || table != nil
        }

        /// True while an aside covers the page, which then takes every touch to put it away.
        var hasAside: Bool { note != nil || picked != nil }

        /// The screen this window is, which is what the text is set for.
        var screen: ReadingScreen { ReadingScreen(windowSize: sheetSize, readsAsABook: readsAsABook) }

        /// How the text is set on this screen.
        var typesetting: ReaderSettings.Typesetting { settings.typesetting(for: screen) }

        /// The page's style on this screen, colours and all.
        var textStyle: ChapterTextStyle { settings.textStyle(on: screen) }

        /// The margin the page is set to on this screen, which waits for the slider to stop.
        var margins: Double { settings.settledMargins(on: screen) }

        /// How the sheet is divided: one page, or two with the binding between them.
        var spread: PageSpread {
            PageSpread(
                sheet: sheetSize,
                safeArea: pageInsets,
                margins: margins,
                textSize: typesetting.fontSize,
                bindsAtMiddle: readsAsABook
            )
        }

        /// Everything pagination depends on. A change to any of it re-lays the chapter.
        var layoutContext: ChapterLayout.Context {
            let spread = spread

            return ChapterLayout.Context(
                style: settings.layoutStyle(on: screen),
                margins: margins,
                pageSize: spread.pageSize,
                safeArea: spread.pageSafeArea
            )
        }

        /// The type size of the running head, which the layout's head band is read off as well.
        var runningHeadSize: CGFloat { typesetting.fontSize * ChapterLayout.Context.runningHeadScale }

        /// Whether the status bar goes away with the controls: only where that moves nothing, under a
        /// notch or in a vertical bar the page makes no room for.
        var hidesStatusBar: Bool {
            isChromeHidden && (safeArea.top >= Self.deviceBandDepth || band.isDownASide)
        }

        /// Deeper than any status bar, shallower than any notch.
        private static let deviceBandDepth: CGFloat = 40

        /// How long the controls take to fade in or out.
        static let chromeFade: Double = 0.25
    }
}
