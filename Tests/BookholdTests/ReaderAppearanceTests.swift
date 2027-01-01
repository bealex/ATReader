//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookRenderer
import DesignSystem
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Bookhold

/// What the reader sets, and what follows from it: which theme the page takes, whether words may
/// break, and where the two things that have to line up end up.
@MainActor
struct ReaderAppearanceTests {
    /// A settings store of its own, so a test neither reads what the device chose nor writes over it.
    private static func settings(_ stored: [String: Any] = [:]) -> ReaderSettings {
        let defaults = UserDefaults(suiteName: "appearance-\(UUID().uuidString)")!

        for (key, value) in stored { defaults.set(value, forKey: key) }

        return ReaderSettings(defaults: defaults)
    }

    // MARK: - Which theme the page takes

    @Test
    func followingTheSystemTurnsWithIt() {
        let settings = Self.settings()

        settings.followsSystem = true
        settings.lightTheme = .paper
        settings.darkTheme = .night

        settings.systemIsDark = false
        #expect(settings.theme == .paper)

        settings.systemIsDark = true
        #expect(settings.theme == .night)
    }

    @Test
    func notFollowingTheSystemKeepsOneThemeThroughIt() {
        let settings = Self.settings()

        settings.followsSystem = false
        settings.fixedTheme = .sepia

        settings.systemIsDark = false
        #expect(settings.theme == .sepia)

        settings.systemIsDark = true
        #expect(settings.theme == .sepia)
    }

    /// "Match the system" was a theme before it was a switch, and meant the same thing.
    @Test
    func aReaderWhoMatchedTheSystemGoesOnMatchingIt() {
        let settings = Self.settings([ "reader.theme": "system" ])

        #expect(settings.followsSystem)
    }

    @Test
    func aReaderWhoChoseAThemeKeepsIt() {
        let settings = Self.settings([ "reader.theme": "sepia" ])

        #expect(!settings.followsSystem)
        #expect(settings.fixedTheme == .sepia)
        #expect(settings.theme == .sepia)
    }

    @Test
    func afreshThePageFollowsTheSystem() {
        let settings = Self.settings()

        #expect(settings.followsSystem)
        #expect(settings.lightTheme == .paper)
        #expect(settings.darkTheme == .night)
    }

    /// Each theme says which half of the day it is for, which is what the switch turns between and what
    /// the status bar and the controls are held to.
    @Test
    func everyThemeSaysWhichHalfOfTheDayItIsFor() {
        #expect(!ReaderSettings.Theme.paper.isDark)
        #expect(!ReaderSettings.Theme.sepia.isDark)
        #expect(ReaderSettings.Theme.night.isDark)
        #expect(ReaderSettings.Theme.green.isDark)

        for theme in ReaderSettings.Theme.allCases {
            #expect(theme.colorScheme == (theme.isDark ? .dark : .light), "\(theme.rawValue)")
        }
    }

    /// The scene is what is asked, and it has to be there to answer: a lookup that finds nothing says
    /// light for ever, which reads as a page that will not follow the system.
    @Test
    func theSystemIsAskedOfSomethingThatCanAnswer() {
        #expect(SystemAppearance.isKnown)

        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        let window = scene?.windows.first

        #expect(SystemAppearance.isDark == (window?.traitCollection.userInterfaceStyle == .dark))
    }

    // MARK: - Hyphenation

    @Test
    func hyphenationReachesTheTypesetter() {
        let settings = Self.settings()

        settings.adjust(Self.folded) { $0.hyphenates = false }
        #expect(!settings.textStyle(on: Self.folded).hyphenates)

        settings.adjust(Self.folded) { $0.hyphenates = true }
        #expect(settings.textStyle(on: Self.folded).hyphenates)
    }

    // MARK: - Each screen set apart

    private static let folded = ReadingScreen(windowSize: CGSize(width: 466, height: 678))
    private static let unfolded = ReadingScreen(windowSize: CGSize(width: 820, height: 678))
    private static let openBook = ReadingScreen(windowSize: CGSize(width: 820, height: 678), readsAsABook: true)

    /// Held half open as a book, the open screen is set apart from the same screen held flat, and starts
    /// from it.
    @Test
    func aBookPostureKeepsItsOwnTypesetting() {
        let settings = Self.settings()

        settings.adopt(Self.unfolded)
        settings.adjust(Self.unfolded) { $0.margins = 40 }
        settings.adopt(Self.openBook)

        #expect(settings.typesetting(for: Self.openBook).margins == 40, "the book didn't start from the flat screen")

        settings.adjust(Self.openBook) { $0.margins = 20 }

        #expect(settings.typesetting(for: Self.openBook).margins == 20)
        #expect(settings.typesetting(for: Self.unfolded).margins == 40, "setting the book moved the flat screen")
    }

    /// Margins set for the open book stay with it: folded, the page is set as it was.
    @Test
    func aScreenKeepsItsOwnTypesetting() {
        let settings = Self.settings()

        settings.adopt(Self.folded)
        settings.adopt(Self.unfolded)
        settings.adjust(Self.unfolded) { $0.margins = 60 }

        #expect(settings.typesetting(for: Self.unfolded).margins == 60)
        #expect(settings.typesetting(for: Self.folded).margins == 24, "setting one screen moved another")
    }

    @Test
    func aScreenSeenForTheFirstTimeStartsFromTheLastOneSet() {
        let settings = Self.settings()

        settings.adjust(Self.folded) { $0.fontSize = 23 }

        #expect(settings.typesetting(for: Self.unfolded).fontSize == 23)
    }

    @Test
    func eachScreenIsKeptAcrossLaunches() throws {
        let suite = "appearance-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))

        ReaderSettings(defaults: defaults).adjust(Self.unfolded) { $0.face = .charter }

        let again = ReaderSettings(defaults: defaults)

        #expect(again.typesetting(for: Self.unfolded).face == .charter)
    }

    /// What was set before screens were set apart is where every screen starts.
    @Test
    func theOneSettingKeptBeforeIsWhereEveryScreenStarts() {
        let settings = Self.settings([ "reader.fontSize": 25.0, "reader.margins": 0.0 ])

        #expect(settings.typesetting(for: Self.folded).fontSize == 25)
        #expect(settings.typesetting(for: Self.folded).margins == 0)
    }

    /// The page waits for the slider to stop before it is set at the new margin.
    @Test
    func aMarginWaitsForTheSliderToStop() {
        let settings = Self.settings()

        settings.adjust(Self.folded) { $0.margins = 40 }

        #expect(settings.typesetting(for: Self.folded).margins == 40)
        #expect(settings.settledMargins(on: Self.folded) == 24)
    }

    /// It reaches the column: the same text breaks into different lines with it and without it.
    @Test
    func aChapterSetWithoutHyphensBreaksElsewhere() async {
        let content = await ChapterContent.prepare(html: "<p>\(Self.prose)</p>")
        let hyphenated = await Self.layout(of: content, hyphenates: true)
        let plain = await Self.layout(of: content, hyphenates: false)

        #expect(hyphenated.typesetLines.map(\.text) != plain.typesetLines.map(\.text))
        // A broken word fills the line it is broken on, so the column takes no more lines for it.
        #expect(hyphenated.typesetLines.count <= plain.typesetLines.count)
    }

    private static func layout(of content: ChapterContent, hyphenates: Bool) async -> ChapterLayout {
        var context = JustificationTests.testContext

        context.style.hyphenates = hyphenates

        return await ChapterLayout.make(
            chapterId: 1,
            content: content,
            heading: ChapterHeading(),
            context: context
        )
    }

    /// Ordinary Russian, long enough in the word to give the dictionary something to break.
    private static let prose = String(
        repeating: "Переселенцы рассказывали удивительные подробности путешествия по незнакомому побережью. ",
        count: 12
    )

    // MARK: - A slider's steps

    @Test
    func aStepIsHeldInsideTheRange() {
        #expect(SteppedSlider.settled(-3, in: 0 ... 16, by: 1) == 0)
        #expect(SteppedSlider.settled(99, in: 0 ... 16, by: 1) == 16)
    }

    /// The point of settling: a tenth added ten times is a point, not a point and a hair.
    @Test
    func tenTenthsMakeOne() {
        var value = 0.0

        for _ in 0 ..< 10 {
            value = SteppedSlider.settled(value + 0.1, in: -0.5 ... 2, by: 0.1)
        }

        #expect(abs(value - 1) < 0.000_001)
    }

    @Test
    func aStepLandsOnTheStep() {
        #expect(SteppedSlider.settled(0.96, in: -0.5 ... 2, by: 0.1) == 1)
        #expect(SteppedSlider.settled(18.4, in: 14 ... 30, by: 1) == 18)
    }

    // MARK: - The controls and the running head

    /// The controls and the book's name read as one line across the page, whatever the type is set at.
    @Test
    func theControlsSitOnTheRunningHead() {
        typealias Reader = ReaderScreen.Chrome

        for safeAreaTop in [ 0.0, 62.0 ] {
            for headSize in [ 14.0, 18.7, 26.0 ] {
                let band = ChapterLayout.Context.leastRunningHeadBand
                let controls = Reader.controlsTop(under: safeAreaTop, headSize: headSize, band: band)
                    + Design.Size.touch / 2
                let head = safeAreaTop + RunningHead.air(band, headSize) + Reader.headLine(headSize) / 2

                #expect(abs(controls - head) < 0.000_001, "head \(headSize) under \(safeAreaTop)")
            }
        }
    }

    /// The controls stand clear of the text, on a screen that keeps no band of its own.
    ///
    /// A control is a fingertip deep and centred on the running head's line, so it hangs below that
    /// line however small the head is set. A phone lends it the notch's depth; an iPad keeps nothing at
    /// the top, and only the band the layout reserves is between the control and the first line.
    @Test
    func theControlsClearTheTextTheyStandOver() {
        typealias Reader = ReaderScreen.Chrome

        for fontSize in [ 14.0, 19.0, 23.0, 30.0 ] {
            for safeAreaTop in [ 0.0, 24.0, 62.0 ] {
                for margins in [ 0.0, 24.0 ] {
                    var context = JustificationTests.testContext

                    context.style.fontSize = fontSize
                    context.margins = margins
                    context.safeArea = EdgeInsets(top: safeAreaTop, leading: 0, bottom: 0, trailing: 0)

                    let head = fontSize * ChapterLayout.Context.runningHeadScale
                    let foot = Reader.controlsTop(under: safeAreaTop, headSize: head, band: context.runningHeadBand)
                        + Design.Size.touch

                    #expect(
                        foot <= context.textRect.minY,
                        "controls reach \(foot), text starts \(context.textRect.minY), \(fontSize)pt under \(safeAreaTop)"
                    )
                }
            }
        }
    }
}
