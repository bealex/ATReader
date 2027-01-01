//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import DesignSystem
import Foundation
import Testing

@testable import Bookhold

/// Which bookmark a cover carries, where it stands, and the dates that decide both.
///
/// The books are generated: only how far each is read, whether its author has finished and when it was
/// read or taken down matter here.
struct ReadingMarkTests {
    // MARK: - The bookmark

    @Test
    func aBookPartReadCarriesItsPercentage() {
        let mark = ReadingMark(Self.book(read: 0.47, isFinished: true))

        #expect(mark?.kind == .reading)
        #expect(mark?.face == .figure(47))
    }

    /// Never a figure of 0 once started, and never 100 while anything is left.
    @Test(arguments: [ (0.001, 1), (0.994, 99) ])
    func aFigureStaysInsideItsEnds(read: Double, shown: Int) {
        #expect(ReadingMark(Self.book(read: read, isFinished: true))?.face == .figure(shown))
    }

    @Test
    func aBookStillBeingWrittenWaitsWithAPencilAtEitherEnd() {
        let unstarted = ReadingMark(Self.book(read: 0, isFinished: false))
        let caughtUp = ReadingMark(Self.book(read: 1, isFinished: false))

        #expect(unstarted?.kind == .waiting)
        #expect(unstarted?.reached == 0)
        #expect(caughtUp?.kind == .waiting)
        #expect(caughtUp?.reached == 1)
    }

    /// The pencil says the reader is waiting on the author. Once the author has written, the book is
    /// part read again and says how far.
    @Test
    func aBookTheAuthorWrotePastIsPartReadAgain() {
        let caughtUp = ReadingMark(Self.book(read: 1, isFinished: false), isFresh: true)

        #expect(caughtUp?.kind == .reading)
        // Never 100 while there is a chapter nobody has read.
        #expect(caughtUp?.face == .figure(99))
    }

    /// The shelf the service files a book on cannot decide this: it says finished, and goes on saying
    /// it when the author writes again.
    @Test
    func aBookFiledAsFinishedIsPartReadAgainToo() {
        let filed = Self.book(read: 0.97, isFinished: false, state: .finished)

        #expect(ReadingMark(filed)?.kind == .waiting)
        #expect(ReadingMark(filed, isFresh: true)?.face == .figure(97))
    }

    /// Nothing read is nothing read, whatever landed, so the pencil stands at the start.
    @Test
    func newChaptersInABookNeverOpenedLeaveThePencil() {
        #expect(ReadingMark(Self.book(read: 0, isFinished: false), isFresh: true)?.kind == .waiting)
    }

    @Test
    func aFinishedBookReadTodayIsTicked() {
        let mark = ReadingMark(Self.book(read: 1, isFinished: true, readAt: .now.addingTimeInterval(-3600)))

        #expect(mark?.kind == .read)
    }

    @Test
    func aFinishedBookReadLongAgoOrNeverStartedCarriesNothing() {
        #expect(ReadingMark(Self.book(read: 1, isFinished: true, readAt: Self.twoDaysAgo)) == nil)
        #expect(ReadingMark(Self.book(read: 0, isFinished: true)) == nil)
    }

    /// A list that isn't about the reader's progress still says the author is writing.
    @Test
    func aListWithoutProgressKeepsOnlyThePencil() {
        #expect(ReadingMark(Self.book(read: 0.5, isFinished: true), showsProgress: false) == nil)
        #expect(ReadingMark(Self.book(read: 0.5, isFinished: false), showsProgress: false)?.reached == 0)
    }

    // MARK: - Where it stands

    /// Neither end hangs its bookmark on a corner: both stand a little in from the cover's edges.
    @Test
    func theBookmarkStandsOffBothEndsOfTheCover() {
        let width: CGFloat = 90

        #expect(BookmarkMark.offset(reached: 0, across: width) == Design.Space.small)
        #expect(
            BookmarkMark.offset(reached: 1, across: width)
                == width - Design.Size.bookmark - Design.Space.extraSmall
        )
    }

    /// The mark ends where the bookmark does, whatever has been read.
    @Test
    func theLineStopsAtTheBookmark() {
        let width: CGFloat = 90
        let mark = BookmarkMark.silhouette(reached: 1, across: width)

        #expect(mark.boundingBox.maxX == width - Design.Space.extraSmall)
    }

    /// The line runs from the cover's own edge, with the bookmark hanging just past its end.
    @Test
    func theBookmarkHangsPastTheLineRead() {
        let width: CGFloat = 101

        #expect(BookmarkMark.line(reached: 0.1, across: width) == width * 0.1)
        #expect(BookmarkMark.offset(reached: 0.1, across: width) == width * 0.1)
    }

    // MARK: - The day after

    @Test
    func aBookReadTodayStaysUnderReading() {
        let today = Self.book(read: 1, isFinished: true, readAt: .now)
        let before = Self.book(read: 1, isFinished: true, readAt: Self.twoDaysAgo)

        #expect(!today.standsOnItsEdge(), "a book read today left the Reading shelf the same day")
        #expect(before.standsOnItsEdge())
    }

    // MARK: - The dates the store keeps

    @Test
    func reachingTheEndDatesTheBookUnlessItArrivedRead() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.book(id: 1, read: 0.5), Self.book(id: 2, read: 0.5) ])
        await store.store(progress: 1, workId: 1)
        await store.store(progress: 1, workId: 2, dated: false)

        #expect(await store.book(id: 1)?.summary.readAt != nil)
        #expect(await store.book(id: 2)?.summary.readAt == nil)
    }

    @Test
    func aBookFinishedWithTheReaderCaughtUpIsJustRead() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [
            Self.book(id: 1, read: 1, isFinished: false), Self.book(id: 2, read: 0.5, isFinished: false),
        ])
        await store.replaceLibrary(with: [ Self.book(id: 1, read: 1), Self.book(id: 2, read: 0.5) ])

        let caughtUp = try #require(await store.book(id: 1)?.summary)

        #expect(caughtUp.isJustRead(), "a book finished under a caught-up reader was not dated as read")
        #expect(!caughtUp.standsOnItsEdge(), "a book finished under a caught-up reader was put away at once")
        #expect(ReadingMark(caughtUp)?.kind == .read)
        #expect(await store.book(id: 2)?.summary.readAt == nil)
    }

    @Test
    func storingContentsDatesTheirCheck() async throws {
        let store = try Self.store()
        let before = Date.now

        await store.replaceLibrary(with: [ Self.book(id: 1, read: 0.5), Self.book(id: 2, read: 0.5) ])
        await store.store(
            chapters: [ BookChapter(id: 10, workId: 1, title: "Глава", sortOrder: 0, textLength: 1000) ],
            workId: 1
        )

        let checked = await store.contentsCheckedAt()

        #expect(try #require(checked[1]) >= before)
        #expect(checked[2] == nil, "a book whose contents were never stored was dated as checked")
    }

    @Test
    func onlyBooksArrivingAfterTheFirstLibraryAreTakenDown() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.book(id: 1, read: 0) ])
        await store.replaceLibrary(with: [ Self.book(id: 1, read: 0), Self.book(id: 2, read: 0) ])

        #expect(await store.book(id: 1)?.summary.takenDownAt == nil)
        #expect(await store.book(id: 2)?.summary.takenDownAt != nil)
    }

    @Test
    func askingForABookTakesItDown() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.book(id: 1, read: 0) ])
        await store.takeDown(workId: 1)

        #expect(await store.book(id: 1)?.summary.takenDownAt != nil)
    }

    // MARK: - A book sold past its free chapters

    @Test
    func aSoldBookReadThroughItsFreeChaptersAsksToBeBought() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.sold(id: 1, status: .sales) ])
        await store.store(chapters: Self.chapters(closingAfter: 2), workId: 1)
        await store.store(progress: 1, workId: 1)

        let book = try #require(await store.book(id: 1)?.summary)

        #expect(book.closedChapterCount == 1)
        #expect(ReadingMark(book)?.kind == .paid)
        #expect(!book.isReadToTheEnd, "the free chapters were taken for the whole book")
        #expect(!book.standsOnItsEdge(), "a book waiting to be bought was put away")
    }

    @Test
    func aSoldBookPartReadShowsHowFarItGot() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.sold(id: 1, status: .sales) ])
        await store.store(chapters: Self.chapters(closingAfter: 2), workId: 1)
        await store.store(progress: 0.4, workId: 1)

        #expect(try ReadingMark(#require(await store.book(id: 1)?.summary))?.kind == .reading)
    }

    @Test
    func aBoughtBookReadThroughIsRead() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.sold(id: 1, status: .sales) ])
        await store.store(chapters: Self.chapters(closingAfter: 3), workId: 1)
        await store.store(progress: 1, workId: 1)

        let book = try #require(await store.book(id: 1)?.summary)

        #expect(book.closedChapterCount == 0)
        #expect(ReadingMark(book)?.kind == .read)
    }

    /// Bought after its contents were stored: the library says so before the contents do.
    @Test
    func aBookBoughtSinceItsContentsAsksForThemAgain() async throws {
        let store = try Self.store()
        var bought = Self.sold(id: 1, status: .sales)

        await store.replaceLibrary(with: [ bought ])
        await store.store(chapters: Self.chapters(closingAfter: 2), workId: 1)

        #expect(try #require(await store.book(id: 1)?.summary).isBoughtSinceItsContents == false)

        bought = Book(
            id: 1, title: bought.title, authorLine: bought.authorLine, coverURL: nil, annotation: nil,
            textLength: 3000, isFinished: true, status: .sales, isPurchased: true, libraryState: .finished
        )
        await store.replaceLibrary(with: [ bought ])

        #expect(try #require(await store.book(id: 1)?.summary).isBoughtSinceItsContents)

        await store.store(chapters: Self.chapters(closingAfter: 3), workId: 1)

        #expect(try #require(await store.book(id: 1)?.summary).isBoughtSinceItsContents == false)
    }

    @Test
    func aFreeBookWithAClosedChapterIsNotForSale() async throws {
        let store = try Self.store()

        await store.replaceLibrary(with: [ Self.sold(id: 1, status: .free) ])
        await store.store(chapters: Self.chapters(closingAfter: 2), workId: 1)
        await store.store(progress: 1, workId: 1)

        #expect(try ReadingMark(#require(await store.book(id: 1)?.summary))?.kind == .read)
    }

    // MARK: - Books to test with

    private static func sold(id: Int, status: BookPricing) -> Book {
        Book(
            id: id,
            title: "Книга",
            authorLine: "Автор",
            coverURL: nil,
            annotation: nil,
            textLength: 3000,
            isFinished: true,
            status: status,
            readingProgress: 0.5,
            hasStartedReading: true,
            libraryState: .reading
        )
    }

    /// Three chapters, the ones past `open` closed to this reader.
    private static func chapters(closingAfter open: Int) -> [BookChapter] {
        (1 ... 3).map { index in
            BookChapter(
                id: 100 + index,
                workId: 1,
                title: "Глава",
                sortOrder: index,
                textLength: 1000,
                isAvailable: index <= open
            )
        }
    }

    private static let twoDaysAgo = Date.now.addingTimeInterval(-2 * Book.standingOut)

    private static func store() throws -> SQLiteBookStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        return SQLiteBookStore(fileURL: folder.appendingPathComponent("library.sqlite"))
    }

    private static func book(
        id: Int = 1,
        read: Double,
        isFinished: Bool = true,
        state: BookShelf = .reading,
        readAt: Date? = nil
    ) -> Book {
        Book(
            id: id,
            title: "Книга",
            authorLine: "Автор",
            coverURL: nil,
            annotation: nil,
            textLength: 1000,
            isFinished: isFinished,
            readingProgress: read,
            hasStartedReading: read > 0,
            libraryState: state,
            readAt: readAt
        )
    }
}
