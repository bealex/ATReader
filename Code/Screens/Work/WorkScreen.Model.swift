//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import AuthorToday
import AuthorTodayBooks
import BookKit
import BookRenderer
import BookStorage
import Foundation

extension WorkScreen {
    @Observable @MainActor
    final class Model {
        let workId: Int

        /// The book as the device has it, shown before the service is asked and kept when it does not
        /// answer. Progress comes from the store rather than the service, which keeps none.
        private(set) var summary: Book?
        /// This book's place in its series, and its title with the series' repeated words taken off.
        ///
        /// Worked out from the books the device holds of the same series, because a numbering is only
        /// visible across several titles. A book whose siblings are not on the shelf keeps its title.
        private(set) var seriesNumber: Int?
        private(set) var shortTitle: String?
        private(set) var details: WorkDetails?
        private(set) var chapters: [BookChapter] = []

        /// The stretches of this book the reader marked, set out under the chapters they stand in.
        private(set) var bookmarks: [Bookmark] = []

        /// A chapter's own marks, in the order they stand in it.
        func bookmarks(inChapter id: Int) -> [Bookmark] {
            bookmarks.filter { $0.chapterId == id }.sorted { $0.startOffset < $1.startOffset }
        }

        func remove(bookmark: Bookmark) {
            bookmarks.removeAll { $0.id == bookmark.id }

            Task { [store] in await store.remove(bookmark: bookmark) }
        }

        private(set) var tags: [String] = []
        private(set) var isLoading = false
        private(set) var errorMessage: String?
        private(set) var isInLibrary = false

        /// Where the copy on this device came from, for a book that came from anywhere but the
        /// service. Nothing for a service book, which is itself the answer.
        private(set) var provenance: LocalBookRecord?

        /// Where this device left off, which is what says how much of each chapter has been read.
        private(set) var position: ReadingPosition?
        private(set) var isUpdatingLibrary = false
        /// The reader asked for this book's new chapters to go unmarked and out of the app's badge.
        private(set) var isQuiet = false

        @ObservationIgnored
        private let session: SessionStore

        @ObservationIgnored
        private let store: SQLiteBookStore

        @ObservationIgnored
        private var hasLoaded = false

        init(workId: Int, session: SessionStore, store: SQLiteBookStore = .shared) {
            self.workId = workId
            self.session = session
            self.store = store
            isQuiet = UpdateBadge.isQuiet(workId)
        }

        /// How far the reader has got in one chapter.
        ///
        /// The device keeps one position per book, so the rest is arithmetic on the chapter order:
        /// everything before the chapter it names has been read, everything after it hasn't.
        enum ChapterState: Equatable {
            case unread
            case reading(Double)
            case read

            /// How far through the chapter the reader is, as the ring draws it.
            var progress: Double {
                switch self {
                    case .unread: 0
                    case let .reading(progress): progress
                    case .read: 1
                }
            }
        }

        /// Reads this book's number out of its series, using the siblings the device holds. The same
        /// routine the library runs, so a book is the same volume on both screens.
        private func readSeriesNumber(of book: Book, among books: [Book]) {
            let siblings = book.series.map { series in books.filter { $0.series == series } } ?? []
            let reading = SeriesNumbering.read(siblings)
            let number = SeriesNumbering.volumes(of: siblings, reading: reading)[book.id]
            let title = reading?.books.first { $0.book.id == book.id }?.title

            if seriesNumber != number { seriesNumber = number }
            if shortTitle != title { shortTitle = title }
        }

        // MARK: - The series the reader gives it

        /// The series and volume this book states, and what the reader set over them.
        private(set) var seriesDraft: SeriesCorrection.Draft?

        /// Every series this book's writer has in the library, to pick from rather than type.
        private(set) var writersSeries: [String] = []

        /// Writes what the reader set on the book's series and volume; `nil` takes both from the book.
        func setSeries(_ edit: SQLiteBookStore.SeriesEdit?) async {
            await SeriesCorrection.save(edit, for: workId, store: store)
            await refreshFromStore()
        }

        func state(of chapter: BookChapter) -> ChapterState {
            // A book read through is read through, whatever place the reader left in it. The two are
            // separate: one is what they did with the book, the other is where they are in it.
            if summary?.isReadToTheEnd == true { return .read }

            guard
                let currentId = positionChapterId,
                let current = chapters.firstIndex(where: { $0.id == currentId }),
                let index = chapters.firstIndex(where: { $0.id == chapter.id })
            else { return .unread }
            guard index >= current else { return .read }
            guard index == current else { return .unread }

            let progress = positionProgress ?? 0
            return progress >= Self.chapterRead ? .read : .reading(progress)
        }

        /// How far into a chapter counts as having read it. The position is the head of the page the
        /// reader is on, so the last page of a chapter never reaches its last character.
        private static let chapterRead = 0.995

        /// The chapter the reader is in: this device's own position, or the service's if it has none.
        private var positionChapterId: Int? { position?.chapterId ?? summary?.lastChapterId }

        private var positionProgress: Double? {
            guard
                let position,
                let chapter = chapters.first(where: { $0.id == position.chapterId }),
                let length = chapter.textLength,
                length > 0
            else { return details?.lastChapterFraction }

            return min(1, max(0, Double(position.characterOffset) / Double(length)))
        }

        var readableChapters: [BookChapter] { chapters.filter(\.isReadable) }

        /// The book is sold, and part of it is closed to this reader. That is what not having bought it
        /// looks like from the outside, and it holds where the service's own purchase flag doesn't
        /// reach: the flag is missing for a guest, and missing means nothing rather than "no".
        var isLockedByPrice: Bool {
            guard summary?.isPaid == true else { return false }

            return chapters.contains { !$0.isReadable }
        }

        /// Where "continue" should land: the chapter this device stopped in, then the one the service
        /// remembers, then the beginning. This device's own position comes first, because it is the only
        /// one that moves when the reader reads here.
        var resumeChapterId: Int? {
            let stopped = [ position?.chapterId, summary?.lastChapterId ].compactMap { $0 }

            return stopped.first { id in readableChapters.contains { $0.id == id } } ?? readableChapters.first?.id
        }

        var canRead: Bool { !readableChapters.isEmpty }

        func loadIfNeeded() async {
            guard !hasLoaded else { return }

            hasLoaded = true
            await refreshFromStore()
            await reload()
        }

        /// Draws the book from the store: what it says about itself, its contents, and where the reader
        /// stopped. This is also how the screen picks up a reading session it has just come back from,
        /// since the service keeps no position of its own.
        ///
        /// Each field is left alone unless it actually changed, so a refresh behind a screen the reader
        /// is already looking at moves only the parts that moved.
        func refreshFromStore() async {
            let stored = await store.book(id: workId)
            let storedChapters = await store.chapters(workId: workId)
            let storedPosition = await store.position(workId: workId)
            let storedBookmarks = await store.bookmarks(workId: workId)
            let record = await store.localBook(workId: workId)

            if position != storedPosition { position = storedPosition }
            if chapters != storedChapters { chapters = storedChapters }
            if bookmarks != storedBookmarks { bookmarks = storedBookmarks }
            if provenance != record { provenance = record }

            guard let stored else { return }

            let books = await store.books()
            let draft = await SeriesCorrection.draft(for: workId, store: store)
            let series = SeriesCorrection.writersSeries(of: stored.summary, among: books)

            readSeriesNumber(of: stored.summary, among: books)

            if seriesDraft != draft { seriesDraft = draft }
            if writersSeries != series { writersSeries = series }

            if summary != stored.summary { summary = stored.summary }
            if tags != stored.tags { tags = stored.tags }

            isInLibrary = (stored.summary.libraryState ?? .none) != .none
        }

        /// Which shelf this copy came off, for the mark on its cover.
        var origin: CoverOrigin {
            guard isLocal else { return .service }

            return provenance?.source == .litres ? .litres : .file
        }

        /// True for a book that came from a file. The service has nothing to say about one.
        var isLocal: Bool { BookNumbering.isLocal(workId) }

        /// The book's page on the service's website. A book from a file has none.
        var sitePage: URL? {
            isLocal ? nil : session.client.configuration.siteURL.appending(path: "work/\(workId)")
        }

        /// Asks the service for the book again, behind whatever the store already put on screen.
        func reload() async {
            guard !isLocal else { return }

            isLoading = true
            errorMessage = nil

            do {
                async let detailsTask = session.client.workDetails(id: workId)
                async let contentsTask = session.client.workContents(id: workId)
                let (loadedDetails, loadedChapters) = try await (detailsTask, contentsTask)

                details = loadedDetails
                await store.store(book: Book(loadedDetails), tags: loadedDetails.tags ?? [])
                await store.store(
                    chapters: loadedChapters.map(BookChapter.init).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) },
                    workId: workId
                )
                // Read back rather than painting what arrived: the service carries none of the progress
                // this device made, so its copy would empty the ring the moment it landed.
                await refreshFromStore()
            } catch let error as AuthorTodayError where error.requiresReauthentication {
                errorMessage = error.localizedDescription
            } catch {
                // A stored copy on screen beats an error message about refreshing it.
                if summary == nil { errorMessage = String(localized: "Couldn’t load this book.") }
            }

            isLoading = false
        }

        /// Puts the book in the reader's library, or takes it out, on the service and on the shelf here.
        /// A book goes in as one being read; where it stands after that is worked out from what has been
        /// written and what has been read.
        func setInLibrary(_ inLibrary: Bool) async {
            guard !isLocal, session.isSignedIn, !isUpdatingLibrary else { return }

            let previous = isInLibrary

            isUpdatingLibrary = true
            isInLibrary = inLibrary

            do {
                try await session.client.updateLibraryState(
                    workIds: [ workId ],
                    state: inLibrary ? .reading : LibraryState.none
                )

                // The shelf draws from the store, so the book lands there now rather than on the next
                // time the library is asked for.
                if var book = summary {
                    book.libraryState = inLibrary ? .reading : BookShelf.none
                    await store.store(book: book)
                    await refreshFromStore()
                }

                BookInbox.shared.libraryChanged()
            } catch {
                isInLibrary = previous
                errorMessage = error.localizedDescription
            }

            isUpdatingLibrary = false
        }

        /// How many chapters the book has gained since the reader last opened it, as the badge counts them.
        var newChapters: Int { isQuiet ? 0 : UpdateBadge.newChapters(for: workId) }

        func setQuiet(_ quiet: Bool) async {
            isQuiet = quiet
            await UpdateBadge.setQuiet(quiet, workId: workId)
            BookInbox.shared.libraryChanged()
        }

        /// True where the book's own file is still on the device, so re-reading it costs a tap.
        var hasKeptFile: Bool { isLocal && LocalBookFiles.hasKeptFile(workId: workId) }

        /// Reads the book again from the file kept when it was imported.
        func reimportFromKeptFile() async {
            guard isLocal else { return }

            errorMessage = nil

            guard
                await BookInbox.shared.reaccept(workId: workId) != nil
            else {
                errorMessage = BookInbox.shared.errorMessage
                return
            }

            await refreshFromStore()
        }

        /// Reads an imported book's file again, over the top of what is already here.
        ///
        /// The file isn't kept once a book is in, so the reader has to name it again. What an imported
        /// book holds is whatever the parser made of the file at the time, and a parser that has since
        /// learned something (pictures, say) can only be applied to the file itself.
        ///
        /// Importing over the book rather than deleting it first is what keeps the reading position:
        /// removing a book takes its position with it, where a file carrying the same book lands on
        /// this row and leaves the position alone.
        func reimport(from url: URL) async {
            guard isLocal else { return }

            errorMessage = nil

            guard
                let work = await BookInbox.shared.accept(url)
            else {
                errorMessage = BookInbox.shared.errorMessage
                return
            }
            guard
                work.id == workId
            else {
                errorMessage = String(
                    localized: "That file is a different book, so it was added to the library on its own."
                )
                return
            }

            await refreshFromStore()
        }

        /// Takes an imported book off the device. There is no copy anywhere else, so this is the one
        /// place a book is really deleted rather than taken off a shelf.
        func deleteLocalBook() async {
            guard isLocal else { return }

            await BookProcessor.shared.stop(workId: workId)
            await BookInstaller.remove(workId: workId)
        }
    }
}
