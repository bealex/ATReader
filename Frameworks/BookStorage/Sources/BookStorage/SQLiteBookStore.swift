//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

// Every section of the store reaches the same private `execute`, `transaction`, `encode` and `decode`,
// so splitting the file would mean opening all four to the rest of the module.
// swiftlint:disable file_length

import BookKit
import Foundation
import Memoirs
import SQLite3

/// The books, chapter lists, chapter bodies and reading positions this device keeps for itself.
///
/// Everything a screen shows comes from here first and from the service second, so the app opens and
/// reads with no network at all. One SQLite file under Application Support, excluded from backup: it is
/// all re-fetchable, and a book kept for offline reading should not go through iCloud.
public actor SQLiteBookStore {
    public static let shared = SQLiteBookStore()

    static let memoir = TracedMemoir(label: "store", memoir: rootMemoir)

    private let fileURL: URL
    private var database: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Every change to where the reader is that another device has to hear about. One listener only.
    public nonisolated let readingChanges: AsyncStream<ReadingChange>
    let readingChangeSink: AsyncStream<ReadingChange>.Continuation
    /// True while a change from another device is written, which is not this device's news to tell.
    var isTakingRemoteChange = false

    public init(fileURL: URL? = nil) {
        (readingChanges, readingChangeSink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1000))

        let base =
            FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Library", isDirectory: true)

        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent("library.sqlite")
        Self.excludeFromBackup(base)
    }

    // MARK: - Books

    /// How many library books the app is still following: still being written, or finished within
    /// `days`, and not yet read to the end.
    ///
    /// A book that was already complete when it reached the library never counts, however recently its
    /// author stopped, because the badge is for writing this device actually watched happen. Books
    /// imported from a file are numbered below zero and have no author still at work, so they are out
    /// too, as are catalogue books the reader only looked at, which have no shelf.
    public func followedBookCount(finishedWithin days: Int = 14) -> Int {
        let cutoff = Date.now.addingTimeInterval(-Double(days) * 24 * 60 * 60).timeIntervalSince1970
        let query = """
            SELECT COUNT(*) FROM work
            WHERE library_state IS NOT NULL
              AND id > 0
              AND finished_when_added = 0
              AND (is_finished = 0 OR (finished_at IS NOT NULL AND finished_at >= ?))
              AND COALESCE(reading_progress, 0) < 1
            """

        guard let statement = Statement(open(), query) else { return 0 }

        statement.bind(1, cutoff)

        guard statement.step() else { return 0 }

        return statement.integer(0)
    }

    public func books(in shelf: BookShelf? = nil) -> [Book] {
        let query =
            shelf == nil
            ? """
            SELECT payload, reading_progress, read_at, taken_down_at, put_away_at, \(Self.closedChapters) FROM work
            WHERE library_state IS NOT NULL ORDER BY last_read_time DESC
            """
            : """
            SELECT payload, reading_progress, read_at, taken_down_at, put_away_at, \(Self.closedChapters) FROM work
            WHERE library_state = ? ORDER BY last_read_time DESC
            """

        guard let statement = Statement(open(), query) else { return [] }

        if let shelf { statement.bind(1, shelf.rawValue) }

        let custom = customSeries()
        let edits = seriesEdits()
        var result: [Book] = []

        while statement.step() {
            guard var summary = decode(Book.self, statement.string(0)) else { continue }

            summary.readingProgress = progress(statement.number(1), or: summary.readingProgress)
            summary.readAt = statement.date(2)
            summary.takenDownAt = statement.date(3)
            summary.putAwayAt = statement.date(4)
            summary.closedChapterCount = statement.integer(5)
            result.append(filed(summary, by: custom, edits: edits))
        }

        return result
    }

    public func book(id: Int) -> StoredBook? {
        let query = """
            SELECT payload, tags, reading_progress, read_at, taken_down_at, put_away_at, \(Self.closedChapters)
            FROM work WHERE id = ?
            """

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, id)

        guard statement.step(), var summary = decode(Book.self, statement.string(0)) else { return nil }

        summary.readingProgress = progress(statement.number(2), or: summary.readingProgress)
        summary.readAt = statement.date(3)
        summary.takenDownAt = statement.date(4)
        summary.putAwayAt = statement.date(5)
        summary.closedChapterCount = statement.integer(6)
        return StoredBook(
            summary: filed(summary, by: customSeries(), edits: seriesEdits()),
            tags: decode([ String ].self, statement.string(1)) ?? []
        )
    }

    /// How many of a work's stored chapters the service says this reader can't open.
    private static let closedChapters = """
        (SELECT COUNT(*) FROM chapter WHERE chapter.work_id = work.id
            AND json_extract(chapter.payload, '$.isAvailable') = 0)
        """

    /// The book under the series the reader gave it and the series the reader filed it in, where they
    /// did either.
    ///
    /// Applied on the way out rather than written into the book, because the service replaces the whole
    /// payload every time it answers and would carry the reader's grouping away with it.
    private func filed(_ summary: Book, by custom: [Int: CustomSeries], edits: [Int: SeriesEdit]) -> Book {
        var result = summary

        // A book off a file keeps its cover inside the app's own container, and the system gives the
        // app a new container every time it is installed. The path written down when the book arrived
        // names a directory that is no longer there, so it is worked out again from the book's number.
        if BookNumbering.isLocal(summary.id), summary.coverURL != nil {
            result.coverURL = LocalBookFiles.coverURL(workId: summary.id)
        }

        if let edit = edits[summary.id] {
            if let series = edit.series { result.seriesTitle = series.isEmpty ? nil : series }
            if let volume = edit.volume { result.seriesOrder = volume }
        }

        guard let own = custom[summary.id] else { return result }

        result.seriesTitle = own.series

        guard let order = own.order else { return result }

        // The place the reader gave it, kept beside the volume the book states rather than on top of
        // it: a book filed by hand still knows which volume of its own series it is.
        result.shelfOrder = order
        return result
    }

    /// How far this device knows the reader has got.
    ///
    /// Its own figure wins outright wherever it has one. What the reader did somewhere else reaches this
    /// device as a position instead, which the column is derived from. Taking the larger of the two was what let one
    /// bad reading pin a book at 100% for good.
    private func progress(_ stored: Double?, or reported: Double?) -> Double? { stored ?? reported }

    /// Records where this device believes the reader has got to in a book, `0…1`.
    ///
    /// Getting to the end dates the book as just read, unless `dated` is false: a book that arrives
    /// already read wasn't read just now.
    public func store(progress: Double, workId: Int, dated: Bool = true) {
        // Every expression in the SET reads the row as it was, so the crossing is judged on the old figure.
        let query = """
            UPDATE work SET
                read_at = CASE
                    WHEN ?3 = 1 AND ?1 >= 1 AND COALESCE(reading_progress, 0) < 1 THEN ?4
                    ELSE read_at
                END,
                reading_progress = ?1
            WHERE id = ?2
            """

        guard let statement = Statement(open(), query) else { return }

        let wasRead = (storedProgress(workId: workId) ?? 0) >= 1

        statement.bind(1, min(1, max(0, progress)))
        statement.bind(2, workId)
        statement.bind(3, dated ? 1 : 0)
        statement.bind(4, Date.now.timeIntervalSince1970)
        statement.execute()

        if wasRead != (progress >= 1) { stateChanged(workId: workId) }
    }

    /// Puts a book out as a cover for the next day, as a reader asking for it by name does.
    public func takeDown(workId: Int) {
        guard let statement = Statement(open(), "UPDATE work SET taken_down_at = ? WHERE id = ?") else { return }

        statement.bind(1, Date.now.timeIntervalSince1970)
        statement.bind(2, workId)
        statement.execute()
        stateChanged(workId: workId)
    }

    /// Stands a book on its edge now, rather than when its day out as a cover runs out.
    public func putAway(workId: Int) {
        guard let statement = Statement(open(), "UPDATE work SET put_away_at = ? WHERE id = ?") else { return }

        statement.bind(1, Date.now.timeIntervalSince1970)
        statement.bind(2, workId)
        statement.execute()
        stateChanged(workId: workId)
    }

    /// Works a book's overall progress out again from where the reader stopped and how long its
    /// chapters are.
    ///
    /// A stored fraction goes stale the moment the author publishes, because all of yesterday's book is
    /// less than all of today's. The position is a character offset in a named chapter, which stays
    /// true, so the fraction is derived from it again every time the contents change. A book already
    /// read to its end is left alone until something is published past where the reader stands.
    func recomputeProgress(workId: Int) {
        guard let position = position(workId: workId) else { return }

        let readable = chapters(workId: workId).filter(\.isReadable)
        let total = readable.reduce(0) { $0 + ($1.textLength ?? 0) }

        // A chapter of unknown length cannot be weighed, and guessing at it would drag a book that was
        // marked read back off the Finished shelf. Leave the stored figure alone instead.
        guard
            total > 0,
            let index = readable.firstIndex(where: { $0.id == position.chapterId }),
            let length = readable[index].textLength
        else { return }

        // A reader standing in the last chapter of a book they read to its end stays at the end. The
        // offset is the head of the page they are on and never the foot of the chapter, so deriving
        // the fraction again would take the book off the Finished shelf every time its contents were
        // stored. A chapter published after theirs is what moves them, and it moves this too.
        if index == readable.count - 1, storedProgress(workId: workId) ?? 0 >= 1 { return }

        let before = readable.prefix(index).reduce(0) { $0 + ($1.textLength ?? 0) }
        let read = before + min(position.characterOffset, length)
        store(progress: Double(read) / Double(total), workId: workId)
    }

    /// What the row says the reader has read of a book, which a recompute may not undo.
    private func storedProgress(workId: Int) -> Double? {
        guard let statement = Statement(open(), "SELECT reading_progress FROM work WHERE id = ?") else { return nil }

        statement.bind(1, workId)

        guard statement.step() else { return nil }

        return statement.number(0)
    }

    public func store(book: Book, tags: [String]? = nil) {
        store(books: [ book ])

        guard let tags, let statement = Statement(open(), "UPDATE work SET tags = ? WHERE id = ?") else { return }

        statement.bind(1, encode(tags))
        statement.bind(2, book.id)
        statement.execute()
    }

    public func store(books: [Book]) { store(books, arrivingAt: .now) }

    /// Stores books, dating any that has just come into the library with `arrival`, which is nothing
    /// for a library arriving whole.
    func store(_ books: [Book], arrivingAt arrival: Date?) {
        transaction {
            guard
                let statement = Statement(open(), Self.storeQuery),
                let lookup = Statement(open(), "SELECT payload FROM work WHERE id = ?")
            else { return }

            for work in books {
                // Merged rather than replaced: the shelf and a book's own details each leave out what
                // the other carries, and the payload is one column holding both.
                var merged = storedWork(work.id, using: lookup).map(work.merged) ?? work

                // Finished is the reader's word for being done with a book, and it cannot hold while
                // the author is still writing one. The service takes that filing once and never
                // revises it when a chapter lands, so a book arriving that way is put back on Reading.
                if merged.libraryState == .finished, merged.isOngoing { merged.libraryState = .reading }

                let shelf = merged.libraryState.flatMap { $0 == BookShelf.none ? nil : $0.rawValue }

                statement.reset()
                statement.bind(1, merged.id)
                statement.bind(2, merged.title)
                statement.bind(3, merged.authorLine)
                statement.bind(4, shelf)
                statement.bind(5, merged.lastReadTime?.timeIntervalSince1970)
                statement.bind(6, merged.readingProgress)
                statement.bind(7, Date.now.timeIntervalSince1970)
                statement.bind(8, encode(merged))
                statement.bind(9, merged.isComplete ? 1 : 0)
                statement.bind(10, merged.isComplete ? 1 : 0)
                statement.bind(11, merged.isComplete ? Date.now.timeIntervalSince1970 : nil)
                statement.bind(12, shelf == nil ? nil : arrival?.timeIntervalSince1970)
                statement.execute()
            }
        }
    }

    private static let storeQuery = """
        INSERT INTO work (
            id, title, author, library_state, last_read_time, reading_progress, updated_at, payload,
            is_finished, finished_when_added, finished_at, taken_down_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            author = excluded.author,
            library_state = excluded.library_state,
            last_read_time = COALESCE(excluded.last_read_time, work.last_read_time),
            reading_progress = COALESCE(work.reading_progress, excluded.reading_progress),
            updated_at = excluded.updated_at,
            payload = excluded.payload,
            is_finished = excluded.is_finished,
            -- finished_when_added is left alone: it records the state the book arrived in.
            -- The stamp is the first completion this device saw, and is dropped if the author
            -- reopens the book so a later completion dates itself again.
            finished_at = CASE
                WHEN excluded.is_finished = 0 THEN NULL
                ELSE COALESCE(work.finished_at, excluded.finished_at)
            END,
            -- A reader caught up when the author finishes has just read a finished book.
            read_at = CASE
                WHEN work.is_finished = 0 AND excluded.is_finished = 1
                    AND COALESCE(work.reading_progress, excluded.reading_progress, 0) >= 1
                    THEN excluded.updated_at
                ELSE work.read_at
            END,
            -- A book the reader only looked at arrives when it reaches a shelf, not when it was seen.
            taken_down_at = CASE
                WHEN work.library_state IS NULL AND excluded.library_state IS NOT NULL
                    THEN COALESCE(excluded.taken_down_at, work.taken_down_at)
                ELSE work.taken_down_at
            END
        """

    /// The book as the payload column already has it, read through a statement the caller reuses.
    private func storedWork(_ id: Int, using statement: Statement) -> Book? {
        statement.reset()
        statement.bind(1, id)

        guard statement.step() else { return nil }

        return decode(Book.self, statement.string(0))
    }

    /// Replaces the shelves wholesale, so a book removed on another device stops showing up here.
    public func replaceLibrary(with works: [Book]) {
        // The first library a device sees has been the reader's all along, so none of it has just arrived.
        store(works, arrivingAt: hasLibrary() ? .now : nil)

        let ids = works.map { String($0.id) }.joined(separator: ",")
        // Books imported from a file are on no shelf the service knows, so they sit outside this.
        execute(
            """
            DELETE FROM work WHERE library_state IS NOT NULL
                AND id NOT IN (\(ids.isEmpty ? "0" : ids))
                AND id NOT IN (SELECT work_id FROM local_book)
            """
        )
    }

    /// Takes one service book off the shelves, leaving the rest of the library as it stands.
    public func takeOffShelves(workId: Int) {
        let query = """
            DELETE FROM work WHERE id = ? AND library_state IS NOT NULL
                AND id NOT IN (SELECT work_id FROM local_book)
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, workId)
        statement.execute()
    }

    private func hasLibrary() -> Bool {
        guard
            let statement = Statement(open(), "SELECT 1 FROM work WHERE library_state IS NOT NULL LIMIT 1")
        else { return false }

        return statement.step()
    }

    // MARK: - Series being watched

    /// Every book of each watched series the device has already seen, keyed by the service's series id.
    public func seenSeriesBooks() -> [Int: Set<Int>] {
        guard let statement = Statement(open(), "SELECT series_id, work_id FROM series_seen") else { return [:] }

        var found: [Int: Set<Int>] = [:]

        while statement.step() { found[statement.integer(0), default: []].insert(statement.integer(1)) }

        return found
    }

    /// Records books as seen in a series, so only a book published after them counts as new.
    public func markSeen(workIds: [Int], inSeries seriesId: Int) {
        let query = "INSERT OR IGNORE INTO series_seen (series_id, work_id) VALUES (?, ?)"

        transaction {
            guard let statement = Statement(open(), query) else { return }

            for workId in workIds {
                statement.reset()
                statement.bind(1, seriesId)
                statement.bind(2, workId)
                statement.execute()
            }
        }
    }

    // MARK: - Series the reader made

    /// A book's place in a series the reader put together.
    public struct CustomSeries: Sendable, Equatable {
        public let series: String
        /// Where the reader dragged this book, and nothing at all until they drag one. Filing books
        /// as a series says which books belong together and nothing about their order: what order
        /// they stand in is the books' own business until the reader says otherwise.
        public let order: Int?
    }

    /// Every book the reader has filed under a series of their own, by merging or by naming one.
    ///
    /// Kept apart from the book itself because the payload is replaced wholesale every time the service
    /// answers, and a grouping written into it would last until the next refresh.
    public func customSeries() -> [Int: CustomSeries] {
        let query = "SELECT work_id, series, place FROM book_series_override WHERE series IS NOT NULL AND series != ''"

        guard let statement = Statement(open(), query) else { return [:] }

        var result: [Int: CustomSeries] = [:]

        while statement.step() {
            guard let series = statement.string(1) else { continue }

            result[statement.integer(0)] = CustomSeries(series: series, order: statement.number(2).map(Int.init))
        }

        return result
    }

    /// Files a run of books as one series, which is writing its name into each book's own series.
    public func store(series: String, workIds: [Int]) {
        // No place. Which books belong together is one thing to say; which order they stand in is
        // another, and the books state that themselves until the reader disagrees.
        let query = """
            INSERT INTO book_series_override (work_id, series) VALUES (?, ?)
            ON CONFLICT(work_id) DO UPDATE SET series = excluded.series, place = NULL
            """

        transaction {
            guard let statement = Statement(open(), query) else { return }

            for workId in workIds {
                statement.reset()
                statement.bind(1, workId)
                statement.bind(2, series)
                statement.execute()
            }
        }
    }

    /// Writes the order the reader put a series into, which is theirs and beats what its books
    /// state about themselves. Only a reader dragging books about says this.
    public func store(order workIds: [Int], series: String) {
        let query = """
            INSERT INTO book_series_override (work_id, series, place) VALUES (?, ?, ?)
            ON CONFLICT(work_id) DO UPDATE SET series = excluded.series, place = excluded.place
            """

        transaction {
            guard let statement = Statement(open(), query) else { return }

            for (index, workId) in workIds.enumerated() {
                statement.reset()
                statement.bind(1, workId)
                statement.bind(2, series)
                statement.bind(3, index + 1)
                statement.execute()
            }
        }
    }

    /// The series and volume the reader gave one book, in place of what its file or the service says.
    public struct SeriesEdit: Sendable, Equatable {
        /// The series to file the book under: empty for none, and `nil` to leave its own alone.
        public let series: String?
        /// The volume it is: nought for none, and `nil` to leave the one it states alone.
        public let volume: Int?

        public init(series: String?, volume: Int?) {
            self.series = series
            self.volume = volume
        }
    }

    /// The series and volume a book states itself, from its file or the service, before anything the
    /// reader set over them.
    public func ownSeries(workId: Int) -> (series: String?, volume: Int?) {
        guard let statement = Statement(open(), "SELECT payload FROM work WHERE id = ?") else { return (nil, nil) }

        statement.bind(1, workId)

        guard statement.step(), let book = decode(Book.self, statement.string(0)) else { return (nil, nil) }

        return (book.series, book.seriesOrder.flatMap { $0 > 0 ? $0 : nil })
    }

    /// Every book whose series or volume the reader set, merged ones included.
    public func seriesEdits() -> [Int: SeriesEdit] {
        guard
            let statement = Statement(open(), "SELECT work_id, series, volume FROM book_series_override")
        else { return [:] }

        var result: [Int: SeriesEdit] = [:]

        while statement.step() {
            result[statement.integer(0)] = SeriesEdit(
                series: statement.string(1),
                volume: statement.number(2).map(Int.init)
            )
        }

        return result
    }

    /// Gives one book the series and volume the reader says it has, or, with `nil`, the ones it came with.
    public func store(seriesEdit edit: SeriesEdit?, workId: Int) {
        guard
            let edit
        else {
            return execute("DELETE FROM book_series_override WHERE work_id = \(workId)")
        }

        // A place in the order of one series means nothing in another.
        let query = """
            INSERT INTO book_series_override (work_id, series, volume) VALUES (?, ?, ?)
            ON CONFLICT(work_id) DO UPDATE SET
                series = excluded.series,
                volume = excluded.volume,
                place = CASE WHEN book_series_override.series IS excluded.series THEN place END
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, workId)
        statement.bind(2, edit.series)
        statement.bind(3, edit.volume)
        statement.execute()
    }

    /// Gives books back to whatever series the service or the file says they belong to, keeping any
    /// volume the reader gave them.
    public func removeFromCustomSeries(workIds: [Int]) {
        let ids = workIds.map(String.init).joined(separator: ",")

        execute(
            "UPDATE book_series_override SET series = NULL, place = NULL WHERE work_id IN (\(ids.isEmpty ? "0" : ids))"
        )
        execute("DELETE FROM book_series_override WHERE series IS NULL AND volume IS NULL")
    }

    // MARK: - Books this device owns

    // MARK: - What the device holds, and where it came from

    private static let provenanceColumns =
        "work_id, fingerprint, imported_at, source, source_id, source_updated_at, content_hash, "
        + "archive_hash, reading_version"

    public func localBook(fingerprint: String) -> LocalBookRecord? {
        localBook(where: "fingerprint = ?") { $0.bind(1, fingerprint) }
    }

    /// Where one book on the shelf came from, for the screen that shows it.
    public func localBook(workId: Int) -> LocalBookRecord? {
        localBook(where: "work_id = ?") { $0.bind(1, workId) }
    }

    /// The book already here whose own text is this one, whatever it arrived in or where it came from.
    public func localBook(contentHash: String) -> LocalBookRecord? {
        localBook(where: "content_hash = ?") { $0.bind(1, contentHash) }
    }

    /// The book already here that came from this place in a service.
    public func localBook(source: BookSource, sourceId: String) -> LocalBookRecord? {
        localBook(where: "source = ? AND source_id = ?") {
            _ = $0.bind(1, source.rawValue)
            $0.bind(2, sourceId)
        }
    }

    /// Every book the device holds, so a synchronisation can tell at a glance what it already has.
    public func localBooks() -> [LocalBookRecord] {
        guard let statement = Statement(open(), "SELECT \(Self.provenanceColumns) FROM local_book") else { return [] }

        var found: [LocalBookRecord] = []

        while statement.step() { found.append(Self.record(statement)) }

        return found
    }

    /// Writes down where a book came from and what it was when it arrived.
    public func store(provenance: LocalBookRecord) {
        let query = """
            UPDATE local_book
            SET source = ?, source_id = ?, source_updated_at = ?, content_hash = ?, archive_hash = ?,
                reading_version = ?
            WHERE work_id = ?
            """

        guard let statement = Statement(open(), query) else { return }

        _ = statement.bind(1, provenance.source.rawValue)
        _ = statement.bind(2, provenance.sourceId)
        _ = statement.bind(3, provenance.sourceUpdatedAt?.timeIntervalSince1970)
        _ = statement.bind(4, provenance.contentHash)
        _ = statement.bind(5, provenance.archiveHash)
        _ = statement.bind(6, provenance.readingVersion)
        _ = statement.bind(7, provenance.workId)
        statement.execute()
    }

    private func localBook(where clause: String, bind: (Statement) -> Void) -> LocalBookRecord? {
        guard
            let statement = Statement(open(), "SELECT \(Self.provenanceColumns) FROM local_book WHERE \(clause)")
        else { return nil }

        bind(statement)

        guard statement.step() else { return nil }

        return Self.record(statement)
    }

    private static func record(_ statement: Statement) -> LocalBookRecord {
        LocalBookRecord(
            workId: statement.integer(0),
            fingerprint: statement.string(1) ?? "",
            importedAt: statement.date(2) ?? .distantPast,
            source: statement.string(3).flatMap(BookSource.init) ?? .file,
            sourceId: statement.string(4),
            sourceUpdatedAt: statement.date(5),
            contentHash: statement.string(6),
            archiveHash: statement.string(7),
            readingVersion: statement.integer(8)
        )
    }

    /// The id a book imported from a file goes under: the one its fingerprint works out to, so every
    /// device files the same book under the same number.
    public func localBookId(fingerprint: String) -> Int {
        if let statement = Statement(open(), "SELECT work_id FROM local_book WHERE fingerprint = ?") {
            statement.bind(1, fingerprint)

            if statement.step() { return statement.integer(0) }
        }

        let workId = freeWorkId(for: fingerprint)

        guard
            let insert = Statement(
                open(),
                "INSERT INTO local_book (work_id, fingerprint, imported_at) VALUES (?, ?, ?)"
            )
        else { return workId }

        insert.bind(1, workId)
        insert.bind(2, fingerprint)
        insert.bind(3, Date.now.timeIntervalSince1970)
        insert.execute()
        return workId
    }

    /// The fingerprint's own id, or the next one after it where another book already holds that.
    func freeWorkId(for fingerprint: String) -> Int {
        var probe = 0

        while isLocalBook(id: BookNumbering.workId(fingerprint: fingerprint, probe: probe)) { probe += 1 }

        return BookNumbering.workId(fingerprint: fingerprint, probe: probe)
    }

    /// Drops every chapter of a book that isn't in the list, text and prepared text with it.
    ///
    /// A corrected file can be shorter than the one it replaces. Storing its chapters only writes the
    /// ones it has, so without this the chapters it dropped would stay in the contents for good.
    public func removeChapters(workId: Int, keeping ids: [Int]) {
        let kept = ids.map(String.init).joined(separator: ",")
        let list = kept.isEmpty ? "0" : kept

        transaction {
            for table in [ "chapter_body", "chapter_content", "chapter" ] {
                let column = table == "chapter" ? "id" : "chapter_id"
                execute("DELETE FROM \(table) WHERE work_id = \(workId) AND \(column) NOT IN (\(list))")
            }
        }
    }

    public func isLocalBook(id: Int) -> Bool {
        guard let statement = Statement(open(), "SELECT 1 FROM local_book WHERE work_id = ?") else { return false }

        statement.bind(1, id)
        return statement.step()
    }

    /// Takes a book off the device outright: its row, its contents, its text and where the reader was.
    ///
    /// Only a local book is ever removed this way. A service book taken off a shelf keeps its rows, so
    /// putting it back doesn't cost a fresh download.
    public func removeBook(id: Int) {
        transaction {
            for table in [ "chapter_body", "chapter_content", "chapter", "reading_position", "reported_position" ] {
                if let statement = Statement(open(), "DELETE FROM \(table) WHERE work_id = ?") {
                    statement.bind(1, id)
                    statement.execute()
                }
            }

            for table in [ "work", "local_book" ] {
                let column = table == "work" ? "id" : "work_id"

                if let statement = Statement(open(), "DELETE FROM \(table) WHERE \(column) = ?") {
                    statement.bind(1, id)
                    statement.execute()
                }
            }
        }
    }

    // MARK: - Chapters

    public func chapters(workId: Int) -> [BookChapter] {
        let query = "SELECT payload FROM chapter WHERE work_id = ? ORDER BY sort_order ASC, id ASC"

        guard let statement = Statement(open(), query) else { return [] }

        statement.bind(1, workId)
        var result: [BookChapter] = []

        while statement.step() {
            guard let chapter = decode(BookChapter.self, statement.string(0)) else { continue }

            result.append(chapter)
        }

        return result
    }

    public func store(chapters: [BookChapter], workId: Int) {
        let held = Set(self.chapters(workId: workId).map(\.id))
        let query = """
            INSERT INTO chapter (id, work_id, sort_order, is_readable, payload)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                work_id = excluded.work_id,
                sort_order = excluded.sort_order,
                is_readable = excluded.is_readable,
                payload = excluded.payload
            """

        transaction {
            guard let statement = Statement(open(), query) else { return }

            for (index, chapter) in chapters.enumerated() {
                statement.reset()
                statement.bind(1, chapter.id)
                statement.bind(2, workId)
                statement.bind(3, chapter.sortOrder ?? index)
                statement.bind(4, chapter.isReadable ? 1 : 0)
                statement.bind(5, encode(chapter))
                statement.execute()
            }
        }

        // A chapter published since the reader said they were done takes the book off Finished. Their
        // word was about the book as it stood, and there is more of it now. The first contents a book
        // ever gets is not that, every chapter of it being new.
        if !held.isEmpty, chapters.contains(where: { !held.contains($0.id) }) { unfinish(workId: workId) }

        recomputeProgress(workId: workId)
        markContentsChecked(workId: workId)
    }

    private func markContentsChecked(workId: Int) {
        guard let statement = Statement(open(), "UPDATE work SET contents_checked_at = ? WHERE id = ?") else { return }

        statement.bind(1, Date.now.timeIntervalSince1970)
        statement.bind(2, workId)
        statement.execute()
    }

    /// When each book's contents were last stored, for the books that have any.
    public func contentsCheckedAt() -> [Int: Date] {
        let query = "SELECT id, contents_checked_at FROM work WHERE contents_checked_at IS NOT NULL"

        guard let statement = Statement(open(), query) else { return [:] }

        var result: [Int: Date] = [:]

        while statement.step() {
            guard let date = statement.date(1) else { continue }

            result[statement.integer(0)] = date
        }

        return result
    }

    /// Takes a book off Finished, leaving it where one still being read stands. True where it was there.
    @discardableResult
    public func unfinish(workId: Int) -> Bool {
        guard var summary = book(id: workId)?.summary, summary.libraryState == .finished else { return false }

        summary.libraryState = .reading
        store(books: [ summary ])
        stateChanged(workId: workId)
        return true
    }

    /// The chapters the service now lists that this device has never seen.
    ///
    /// A book with nothing stored yet has no news to report: everything already published is not new.
    /// Stores a book's contents and answers which chapters were new, in one step: two sweeps at once
    /// would otherwise each count the same chapters.
    public func takeIn(chapters: [BookChapter], workId: Int) -> [Int] {
        let fresh = unseenChapters(workId: workId, in: chapters)

        store(chapters: chapters, workId: workId)
        return fresh
    }

    public func unseenChapters(workId: Int, in current: [BookChapter]) -> [Int] {
        let known = Set(chapters(workId: workId).map(\.id))

        guard !known.isEmpty else { return [] }

        return current.filter(\.isReadable).map(\.id).filter { !known.contains($0) }
    }

    // MARK: - Chapter bodies

    public func body(workId: Int, chapterId: Int) -> ChapterBody? {
        let query = "SELECT title, html, last_modification_time FROM chapter_body WHERE chapter_id = ? AND work_id = ?"

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, chapterId)
        statement.bind(2, workId)

        guard statement.step(), let html = statement.string(1) else { return nil }

        return ChapterBody(
            id: chapterId,
            title: statement.string(0),
            html: html,
            lastModificationTime: statement.date(2)
        )
    }

    public func hasBody(workId: Int, chapterId: Int) -> Bool {
        guard
            let statement = Statement(open(), "SELECT 1 FROM chapter_body WHERE chapter_id = ? AND work_id = ?")
        else { return false }

        statement.bind(1, chapterId)
        statement.bind(2, workId)
        return statement.step()
    }

    public func storedBodyIds(workId: Int) -> Set<Int> {
        guard
            let statement = Statement(open(), "SELECT chapter_id FROM chapter_body WHERE work_id = ?")
        else { return [] }

        statement.bind(1, workId)
        var result: Set<Int> = []

        while statement.step() { result.insert(statement.integer(0)) }

        return result
    }

    public func store(body: ChapterBody, workId: Int) {
        let query = """
            INSERT INTO chapter_body (chapter_id, work_id, title, html, last_modification_time, stored_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(chapter_id) DO UPDATE SET
                work_id = excluded.work_id,
                title = excluded.title,
                html = excluded.html,
                last_modification_time = excluded.last_modification_time,
                stored_at = excluded.stored_at
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, body.id)
        statement.bind(2, workId)
        statement.bind(3, body.title)
        statement.bind(4, body.html)
        statement.bind(5, body.lastModificationTime?.timeIntervalSince1970)
        statement.bind(6, Date.now.timeIntervalSince1970)
        statement.execute()
    }

    // MARK: - Chapter text the typesetter has already been through

    /// The prepared text for one chapter, where what is stored was made from the text now on the device.
    ///
    /// The caller passes the hash it expects. A chapter whose source has changed since it was prepared
    /// answers `nil` rather than yesterday's paragraphs, which is what makes a re-imported book pick up
    /// its new chapters without being told which ones they are.
    public func preparedChapter(workId: Int, chapterId: Int, contentHash: String) -> PreparedChapter? {
        let query = """
            SELECT content_hash, chain_hash, packed, content FROM chapter_content
            WHERE chapter_id = ? AND work_id = ? AND content_hash = ?
            """

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, chapterId)
        statement.bind(2, workId)
        statement.bind(3, contentHash)

        guard statement.step(), let stored = statement.string(0), let chain = statement.string(1) else { return nil }

        if let content = statement.data(2).flatMap(ChapterContent.init(packed:)) {
            return PreparedChapter(chapterId: chapterId, contentHash: stored, chainHash: chain, content: content)
        }

        // A chapter kept before it was packed is still good, and preparing it again costs far more
        // than reading it this once. It's packed on the way out, so the next reading is the quick one.
        guard let content = decode(ChapterContent.self, statement.string(3)) else { return nil }

        let prepared = PreparedChapter(chapterId: chapterId, contentHash: stored, chainHash: chain, content: content)

        store(prepared: prepared, workId: workId)
        return prepared
    }

    /// One chapter's own text hash, which is what a measuring run folds into its chain.
    public func contentHash(workId: Int, chapterId: Int) -> String? {
        let query = "SELECT content_hash FROM chapter_content WHERE chapter_id = ? AND work_id = ?"

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, chapterId)
        statement.bind(2, workId)

        guard statement.step() else { return nil }

        return statement.string(0)
    }

    /// Every chapter whose text is held and not prepared, the one each book opens on first.
    ///
    /// After those, in the order the books run: every book's first chapter before any book's second.
    public func unpreparedChapters() -> [ChapterPlace] {
        let query = """
            SELECT body.work_id, body.chapter_id FROM chapter_body body
            LEFT JOIN chapter_content content ON content.chapter_id = body.chapter_id
            LEFT JOIN reading_position position ON position.work_id = body.work_id
            LEFT JOIN chapter ON chapter.id = body.chapter_id
            WHERE content.chapter_id IS NULL
            ORDER BY
                CASE WHEN position.chapter_id = body.chapter_id THEN 0 ELSE 1 END,
                chapter.sort_order,
                body.work_id
            """

        guard let statement = Statement(open(), query) else { return [] }

        var result: [ChapterPlace] = []

        while statement.step() {
            result.append(ChapterPlace(workId: statement.integer(0), chapterId: statement.integer(1)))
        }

        return result
    }

    /// Drops every prepared chapter, for a typesetter whose rules have moved on from the ones that made them.
    public func forgetPreparedChapters() {
        execute("DELETE FROM chapter_content")
    }

    /// Packs every chapter an earlier build kept as JSON, once: the file's version says so afterwards.
    ///
    /// A chapter at a time, giving the store up between them, so a library's worth of it never holds
    /// up whoever else is asking. One that no longer reads is dropped, and prepared again when wanted.
    public func packKeptChapters() async {
        guard userVersion() < Self.packedVersion else { return }

        while let kept = nextChapterKeptAsJSON() {
            if let content = decode(ChapterContent.self, kept.json) {
                store(
                    prepared: PreparedChapter(
                        chapterId: kept.chapterId,
                        contentHash: kept.contentHash,
                        chainHash: kept.chainHash,
                        content: content
                    ),
                    workId: kept.workId
                )
            } else if let statement = Statement(open(), "DELETE FROM chapter_content WHERE chapter_id = ?") {
                statement.bind(1, kept.chapterId)
                statement.execute()
            }

            await Task.yield()
        }

        execute("PRAGMA user_version = \(Self.packedVersion)")
    }

    /// The file's version once every chapter in it is packed.
    private static let packedVersion = 7

    private struct KeptAsJSON {
        let chapterId: Int
        let workId: Int
        let contentHash: String
        let chainHash: String
        let json: String?
    }

    private func nextChapterKeptAsJSON() -> KeptAsJSON? {
        let query = """
            SELECT chapter_id, work_id, content_hash, chain_hash, content FROM chapter_content
            WHERE packed IS NULL LIMIT 1
            """

        guard let statement = Statement(open(), query), statement.step() else { return nil }

        return KeptAsJSON(
            chapterId: statement.integer(0),
            workId: statement.integer(1),
            contentHash: statement.string(2) ?? "",
            chainHash: statement.string(3) ?? "",
            json: statement.string(4)
        )
    }

    public func store(prepared: PreparedChapter, workId: Int) {
        let query = """
            INSERT INTO chapter_content (chapter_id, work_id, content_hash, chain_hash, content, packed, stored_at)
            VALUES (?, ?, ?, ?, '', ?, ?)
            ON CONFLICT(chapter_id) DO UPDATE SET
                work_id = excluded.work_id,
                content_hash = excluded.content_hash,
                chain_hash = excluded.chain_hash,
                content = excluded.content,
                packed = excluded.packed,
                stored_at = excluded.stored_at
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, prepared.chapterId)
        statement.bind(2, workId)
        statement.bind(3, prepared.contentHash)
        statement.bind(4, prepared.chainHash)
        statement.bind(5, prepared.content.packed())
        statement.bind(6, Date.now.timeIntervalSince1970)
        statement.execute()
    }

    // MARK: - Reading positions

    public func position(workId: Int) -> ReadingPosition? {
        let query = "SELECT chapter_id, character_offset, updated_at FROM reading_position WHERE work_id = ?"

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, workId)

        guard statement.step() else { return nil }

        return ReadingPosition(
            workId: workId,
            chapterId: statement.integer(0),
            characterOffset: statement.integer(1),
            updatedAt: statement.date(2) ?? .now
        )
    }

    public func store(position: ReadingPosition) {
        let query = """
            INSERT INTO reading_position (work_id, chapter_id, character_offset, updated_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(work_id) DO UPDATE SET
                chapter_id = excluded.chapter_id,
                character_offset = excluded.character_offset,
                updated_at = excluded.updated_at
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, position.workId)
        statement.bind(2, position.chapterId)
        statement.bind(3, position.characterOffset)
        statement.bind(4, position.updatedAt.timeIntervalSince1970)
        statement.execute()
        recomputeProgress(workId: position.workId)
        tell(.position(workId: position.workId))
    }

    /// What this device last told the service about a book, so the same position coming back from the
    /// service is known for its own.
    public func reported(workId: Int) -> ReportedPosition? {
        let query = "SELECT chapter_id, chapter_progress FROM reported_position WHERE work_id = ?"

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, workId)

        guard statement.step() else { return nil }

        return ReportedPosition(
            workId: workId,
            chapterId: statement.integer(0),
            chapterProgress: statement.number(1) ?? 0
        )
    }

    public func store(reported: ReportedPosition) {
        let query = """
            INSERT INTO reported_position (work_id, chapter_id, chapter_progress)
            VALUES (?, ?, ?)
            ON CONFLICT(work_id) DO UPDATE SET
                chapter_id = excluded.chapter_id,
                chapter_progress = excluded.chapter_progress
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, reported.workId)
        statement.bind(2, reported.chapterId)
        statement.bind(3, reported.chapterProgress)
        statement.execute()
    }

    // MARK: - Bookmarks

    /// Every mark in a book, in the order the chapters stand and then down each chapter.
    public func bookmarks(workId: Int) -> [Bookmark] {
        let query = """
            SELECT chapter_id, start_offset, end_offset, created_at, text, occurrence, page_start, page_line
            FROM bookmark WHERE work_id = ? ORDER BY chapter_id, start_offset
            """

        guard let statement = Statement(open(), query) else { return [] }

        statement.bind(1, workId)

        var found: [Bookmark] = []

        while statement.step() {
            found.append(Bookmark(
                workId: workId,
                chapterId: statement.integer(0),
                startOffset: statement.integer(1),
                endOffset: statement.integer(2),
                text: statement.string(4),
                occurrence: statement.integer(5),
                pageStart: statement.number(6).map(Int.init),
                lineOnPage: statement.number(7).map(Int.init),
                createdAt: statement.date(3) ?? .now
            ))
        }

        return found
    }

    /// Puts a mark in, or moves the end of the one already beginning there.
    public func store(bookmark: Bookmark) {
        let query = """
            INSERT INTO bookmark
                (work_id, chapter_id, start_offset, end_offset, created_at, text, occurrence, page_start, page_line)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(work_id, chapter_id, start_offset) DO UPDATE SET
                end_offset = excluded.end_offset,
                created_at = excluded.created_at,
                text = excluded.text,
                occurrence = excluded.occurrence,
                page_start = excluded.page_start,
                page_line = excluded.page_line
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, bookmark.workId)
        statement.bind(2, bookmark.chapterId)
        statement.bind(3, bookmark.startOffset)
        statement.bind(4, bookmark.endOffset)
        statement.bind(5, bookmark.createdAt.timeIntervalSince1970)
        statement.bind(6, bookmark.text)
        statement.bind(7, bookmark.occurrence)
        statement.bind(8, bookmark.pageStart)
        statement.bind(9, bookmark.lineOnPage)
        statement.execute()
        tell(.bookmark(BookmarkPlace(bookmark)))
    }

    public func remove(bookmark: Bookmark) {
        let query = "DELETE FROM bookmark WHERE work_id = ? AND chapter_id = ? AND start_offset = ?"

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, bookmark.workId)
        statement.bind(2, bookmark.chapterId)
        statement.bind(3, bookmark.startOffset)
        statement.execute()
        tell(.bookmarkRemoved(BookmarkPlace(bookmark)))
    }

    // MARK: - Copying the whole thing

    /// Writes a clean copy of the store to a file of its own.
    ///
    /// `VACUUM INTO` rather than copying the file: the database is open while this runs, and a copy
    /// taken with the file system behind SQLite's back can catch it mid-write and carry a journal it
    /// no longer has. What comes out is one tidy file with nothing alongside it.
    public func copy(to url: URL) throws {
        // The statement refuses to write over anything, so whatever stood there goes first.
        try? FileManager.default.removeItem(at: url)

        guard let database = open() else { throw ArchiveError.unreadable }

        let quoted = url.path.replacingOccurrences(of: "'", with: "''")
        var message: UnsafeMutablePointer<CChar>?

        guard
            sqlite3_exec(database, "VACUUM INTO '\(quoted)'", nil, nil, &message) == SQLITE_OK
        else {
            let reason = message.map { String(cString: $0) } ?? "unknown"

            sqlite3_free(message)
            throw ArchiveError.copyFailed(reason)
        }
    }

    /// Where the store keeps itself, for whatever has to put a different file there.
    public var path: String { fileURL.path }

    /// Lets go of the file, so something else can put a different one in its place.
    ///
    /// The next question asked of the store opens it again, which is what makes a restore a matter of
    /// swapping a file rather than of restarting the app.
    public func close() {
        guard let database else { return }

        sqlite3_close(database)
        self.database = nil
    }

    // MARK: - Housekeeping

    /// Chapter bodies only. Book lists, contents and reading positions stay, since they cost almost
    /// nothing and are what makes the app usable offline.
    ///
    /// A book imported from a file is left alone. The service can send its text again and this cannot:
    /// the copy here is the only one, and clearing it would throw the book away.
    public func clearDownloads() {
        execute("DELETE FROM chapter_body WHERE work_id NOT IN (SELECT work_id FROM local_book)")
        execute("DELETE FROM chapter_content WHERE work_id NOT IN (SELECT work_id FROM local_book)")
        execute("VACUUM")
    }

    /// How much room the library file takes on the disk, the journal beside it included.
    ///
    /// The file rather than what its rows add up to. `LENGTH` over a text column counts characters, so
    /// a library of Russian books measured that way comes out at half its size, and the pages a
    /// cleared-out book leaves behind belong to the file until it is vacuumed.
    public func diskUsage() -> Int64 {
        Self.beside.reduce(Int64(0)) { total, suffix in
            total + DiskSpace.taken(by: URL(fileURLWithPath: fileURL.path + suffix))
        }
    }

    /// The database, and the two files SQLite keeps beside it.
    private static let beside = [ "", "-wal", "-shm" ]

    // MARK: - The database itself

    @discardableResult
    func open() -> OpaquePointer? {
        if let database { return database }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX

        guard
            sqlite3_open_v2(fileURL.path, &handle, flags, nil) == SQLITE_OK
        else {
            Self.memoir.error("could not open \(safe: self.fileURL.lastPathComponent)")
            return nil
        }

        database = handle
        execute("PRAGMA journal_mode = WAL")
        execute("PRAGMA synchronous = NORMAL")
        migrate()
        return handle
    }

    private func migrate() {
        createWorkTable()
        createChapterTables()
        createPositionTable()
        // The table merges were kept in before they became overrides, for the migrations written against it.
        if userVersion() < 5 { createSeriesTable() }

        createSeriesEditTable()
        createLocalBookTable()
        createBookmarkTable()
        createContentTable()
        createCoverShapeTable()
        createBookShapeTable()
        createAuthorAliasTable()
        createSeriesSeenTable()
        addCompletionColumns()
        addReadingDates()
        addPutAwayDate()
        addContentsCheckedDate()
        addProvenanceColumns()
        addReadingVersion()
        addBookmarkText()
        addBookmarkPage()
        repairProgress()
        markServiceBooksRead()
        countSeriesFromOne()
        forgetArrangedOrders()
        foldMergesIntoOverrides()
        dropLayoutCaches()
        createCloudTables()
        renumberCountedBooks()
    }

    /// Adds the columns that say where a book came from, for a store made before it could tell.
    ///
    /// Everything already here was picked out by the reader, since that was the only way in when it
    /// arrived, and it carries no hashes: they are worked out when a book is read, and nothing is going
    /// to read these again to fill them in.
    private func addProvenanceColumns() {
        guard !columns(of: "local_book").contains("source") else { return }

        execute("ALTER TABLE local_book ADD COLUMN source TEXT NOT NULL DEFAULT 'file'")
        execute("ALTER TABLE local_book ADD COLUMN source_id TEXT")
        execute("ALTER TABLE local_book ADD COLUMN source_updated_at REAL")
        execute("ALTER TABLE local_book ADD COLUMN content_hash TEXT")
        execute("ALTER TABLE local_book ADD COLUMN archive_hash TEXT")
        execute("CREATE INDEX IF NOT EXISTS local_book_by_content ON local_book (content_hash)")
        execute("CREATE INDEX IF NOT EXISTS local_book_by_source ON local_book (source, source_id)")
    }

    /// Adds the words a mark stands on, for a store made before a mark kept any.
    ///
    /// Nothing fills them in. A mark already here was written against offsets that the reading it was
    /// made under has very likely moved since, so the words under those offsets now are not the words
    /// that were marked, and writing them down would make a wrong mark look like a sure one.
    private func addBookmarkText() {
        guard !columns(of: "bookmark").contains("text") else { return }

        execute("ALTER TABLE bookmark ADD COLUMN text TEXT")
        execute("ALTER TABLE bookmark ADD COLUMN occurrence INTEGER NOT NULL DEFAULT 0")
    }

    /// Adds the page a mark was made on, for a store made before a mark kept one.
    ///
    /// The reader fills them in, a chapter at a time as it lays one out, since only a page size and a
    /// face settle where a page begins and neither is anything the database knows.
    private func addBookmarkPage() {
        guard !columns(of: "bookmark").contains("page_start") else { return }

        execute("ALTER TABLE bookmark ADD COLUMN page_start INTEGER")
        execute("ALTER TABLE bookmark ADD COLUMN page_line INTEGER")
    }

    /// Adds the column saying which build's reading of a file a book holds.
    ///
    /// Everything already here was read by a build that did not count, which is what a zero says, so
    /// every book on the device is read again once and dated from then on.
    private func addReadingVersion() {
        guard !columns(of: "local_book").contains("reading_version") else { return }

        execute("ALTER TABLE local_book ADD COLUMN reading_version INTEGER NOT NULL DEFAULT 0")
    }

    /// Adds the columns that date a book's writing, for a store made before they existed.
    ///
    /// A book already complete when this runs finished before the app ever watched it, which is the
    /// same thing as having been added complete, so it is marked that way and never counts.
    private func addCompletionColumns() {
        let existing = workColumns()

        guard !existing.contains("finished_when_added") else { return }

        execute("ALTER TABLE work ADD COLUMN is_finished INTEGER NOT NULL DEFAULT 0")
        execute("ALTER TABLE work ADD COLUMN finished_when_added INTEGER NOT NULL DEFAULT 0")
        execute("ALTER TABLE work ADD COLUMN finished_at REAL")

        guard let statement = Statement(open(), "SELECT id, payload FROM work") else { return }

        var complete: [Int] = []

        while statement.step() {
            guard let work = decode(Book.self, statement.string(1)), work.isComplete else { continue }

            complete.append(statement.integer(0))
        }

        guard !complete.isEmpty else { return }

        let ids = complete.map(String.init).joined(separator: ",")
        execute("UPDATE work SET is_finished = 1, finished_when_added = 1 WHERE id IN (\(ids))")
    }

    /// Adds the columns that date a book's last reading and its last time out as a cover. Everything
    /// already here has neither, which leaves it standing wherever its progress puts it.
    private func addReadingDates() {
        guard !workColumns().contains("read_at") else { return }

        execute("ALTER TABLE work ADD COLUMN read_at REAL")
        execute("ALTER TABLE work ADD COLUMN taken_down_at REAL")
    }

    /// Adds the column that dates a book being put away by hand. Everything already here was put away
    /// by the day after reading it running out, if at all.
    private func addPutAwayDate() {
        guard !workColumns().contains("put_away_at") else { return }

        execute("ALTER TABLE work ADD COLUMN put_away_at REAL")
    }

    /// Adds the column that dates a book's contents being asked for. Nothing already here has one, so
    /// every book with an update time is asked once.
    private func addContentsCheckedDate() {
        guard !workColumns().contains("contents_checked_at") else { return }

        execute("ALTER TABLE work ADD COLUMN contents_checked_at REAL")
    }

    private func workColumns() -> Set<String> { columns(of: "work") }

    func columns(of table: String) -> Set<String> {
        guard let statement = Statement(open(), "PRAGMA table_info(\(table))") else { return [] }

        var names: Set<String> = []

        while statement.step() {
            guard let name = statement.string(1) else { continue }

            names.insert(name)
        }

        return names
    }

    private func createSeriesTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS book_series (
                work_id INTEGER PRIMARY KEY,
                series TEXT NOT NULL,
                sort_order INTEGER NOT NULL
            )
            """
        )
    }

    /// Everything the reader says about one book's series: its name, its volume, and where they
    /// dragged it. Merging books into a series is writing its name here.
    private func createSeriesEditTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS book_series_override (
                work_id INTEGER PRIMARY KEY,
                series TEXT,
                volume INTEGER,
                place INTEGER
            )
            """
        )

        if !columns(of: "book_series_override").contains("place") {
            execute("ALTER TABLE book_series_override ADD COLUMN place INTEGER")
        }

        // The first table had a series in every row, so it held no volume on its own. Its rows carry over.
        guard !columns(of: "book_series_edit").isEmpty else { return }

        execute(
            // swiftlint:disable:next line_length
            "INSERT OR IGNORE INTO book_series_override (work_id, series, volume) SELECT work_id, series, volume FROM book_series_edit"
        )
        execute("DROP TABLE book_series_edit")
    }

    /// Moves the series the reader merged into the one table that says what they set on a book. Where a
    /// book was both merged and given a series, the merge stands, as it did on the way out.
    private func foldMergesIntoOverrides() {
        guard userVersion() < 5 else { return }

        if !columns(of: "book_series").isEmpty {
            execute(
                """
                INSERT INTO book_series_override (work_id, series, place)
                SELECT work_id, series, sort_order FROM book_series WHERE true
                ON CONFLICT(work_id) DO UPDATE SET series = excluded.series, place = excluded.place
                """
            )
            execute("DROP TABLE book_series")
        }

        execute("PRAGMA user_version = 5")
    }

    private func createLocalBookTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS local_book (
                work_id INTEGER PRIMARY KEY,
                fingerprint TEXT NOT NULL UNIQUE,
                imported_at REAL NOT NULL
            )
            """
        )
    }

    /// What shape each cover turned out to be, so a shelf can stand its books at the right height
    /// before it has their pictures. Keyed by the address the picture came from, since a cover is
    /// shared by every copy of a book that names it.
    private func createCoverShapeTable() {
        execute("CREATE TABLE IF NOT EXISTS cover_shape (url TEXT PRIMARY KEY, aspect REAL NOT NULL)")
    }

    /// What shape each book stands in, kept by the book rather than by the address of its picture.
    ///
    /// A cover kept on this device is named by a path through the app's container, and that path is a
    /// different one after every install. Anything filed under it is lost the next time the app is
    /// built, which a shelf shows as books cut to a slot they were laid out in at a guess.
    private func createBookShapeTable() {
        execute("CREATE TABLE IF NOT EXISTS book_shape (work_id INTEGER PRIMARY KEY, cover REAL, spine REAL)")
    }

    /// The names one writer goes by, and the one the reader picked to hold them under.
    ///
    /// Two services spell a name two ways, with a patronymic and without, and nothing in either of
    /// them says the two are one person. Only the reader knows, so what they say is kept.
    private func createAuthorAliasTable() {
        execute("CREATE TABLE IF NOT EXISTS author_alias (name TEXT PRIMARY KEY, canonical TEXT NOT NULL)")
    }

    /// Which books of each series the device has seen, so a series' next book can be told from its old ones.
    private func createSeriesSeenTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS series_seen (
                series_id INTEGER NOT NULL,
                work_id INTEGER NOT NULL,
                PRIMARY KEY (series_id, work_id)
            )
            """
        )
    }

    /// Every name held under another, read in one go: the shelf files each book by its author
    /// while it is laying the library out.
    public func authorAliases() -> [String: String] {
        guard let statement = Statement(open(), "SELECT name, canonical FROM author_alias") else { return [:] }

        var found: [String: String] = [:]

        while statement.step() { found[statement.string(0) ?? ""] = statement.string(1) ?? "" }

        return found
    }

    /// Holds several spellings of one name under the one the reader picked.
    public func store(aliases: [String], canonical: String) {
        let query = """
            INSERT INTO author_alias (name, canonical) VALUES (?, ?)
            ON CONFLICT(name) DO UPDATE SET canonical = excluded.canonical
            """

        transaction {
            guard let statement = Statement(open(), query) else { return }

            for name in aliases {
                statement.reset()
                statement.bind(1, name)
                statement.bind(2, canonical)
                statement.execute()
            }
        }
    }

    /// Every cover shape known, read in one go: a shelf asks about all of its books at once and
    /// needs the answer before it draws.
    public func coverShapes() -> [String: Double] {
        guard let statement = Statement(open(), "SELECT url, aspect FROM cover_shape") else { return [:] }

        var found: [String: Double] = [:]

        while statement.step() { found[statement.string(0) ?? ""] = statement.number(1) ?? 0 }

        return found
    }

    public func store(coverShape aspect: Double, url: String) {
        let query = """
            INSERT INTO cover_shape (url, aspect) VALUES (?, ?)
            ON CONFLICT(url) DO UPDATE SET aspect = excluded.aspect
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, url)
        statement.bind(2, aspect)
        statement.execute()
    }

    /// Every book's shape, read in one go: a shelf asks about all of its books at once and needs the
    /// answer before it draws.
    public func bookShapes() -> [Int: BookShape] {
        guard let statement = Statement(open(), "SELECT work_id, cover, spine FROM book_shape") else { return [:] }

        var found: [Int: BookShape] = [:]

        while statement.step() {
            found[statement.integer(0)] = BookShape(cover: statement.number(1), spine: statement.number(2))
        }

        return found
    }

    /// Keeps whichever of the two shapes is known, leaving the other as it stands: a spine is measured
    /// from the book's own length and a cover from its picture, and the two are learned apart.
    public func store(shape: BookShape, workId: Int) {
        let query = """
            INSERT INTO book_shape (work_id, cover, spine) VALUES (?, ?, ?)
            ON CONFLICT(work_id) DO UPDATE SET
                cover = COALESCE(excluded.cover, cover),
                spine = COALESCE(excluded.spine, spine)
            """

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, workId)
        statement.bind(2, shape.cover)
        statement.bind(3, shape.spine)
        statement.execute()
    }

    private func createContentTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS chapter_content (
                chapter_id INTEGER PRIMARY KEY,
                work_id INTEGER NOT NULL,
                content_hash TEXT NOT NULL,
                chain_hash TEXT NOT NULL,
                content TEXT NOT NULL,
                stored_at REAL NOT NULL
            )
            """
        )
        execute("CREATE INDEX IF NOT EXISTS content_by_work ON chapter_content (work_id)")

        // The chapter as bytes, which is what is read back. `content` held it as JSON and is left
        // empty on every row written since.
        if !columns(of: "chapter_content").contains("packed") {
            execute("ALTER TABLE chapter_content ADD COLUMN packed BLOB")
        }
    }

    private func createWorkTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS work (
                id INTEGER PRIMARY KEY,
                title TEXT NOT NULL,
                author TEXT,
                library_state TEXT,
                last_read_time REAL,
                reading_progress REAL,
                updated_at REAL NOT NULL,
                tags TEXT,
                payload TEXT NOT NULL,
                is_finished INTEGER NOT NULL DEFAULT 0,
                finished_when_added INTEGER NOT NULL DEFAULT 0,
                finished_at REAL,
                read_at REAL,
                taken_down_at REAL,
                put_away_at REAL,
                contents_checked_at REAL
            )
            """
        )
    }

    private func createChapterTables() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS chapter (
                id INTEGER PRIMARY KEY,
                work_id INTEGER NOT NULL,
                sort_order INTEGER,
                is_readable INTEGER,
                payload TEXT NOT NULL
            )
            """
        )
        execute("CREATE INDEX IF NOT EXISTS chapter_by_work ON chapter (work_id, sort_order)")
        execute(
            """
            CREATE TABLE IF NOT EXISTS chapter_body (
                chapter_id INTEGER PRIMARY KEY,
                work_id INTEGER NOT NULL,
                title TEXT,
                html TEXT NOT NULL,
                last_modification_time REAL,
                stored_at REAL NOT NULL
            )
            """
        )
        execute("CREATE INDEX IF NOT EXISTS body_by_work ON chapter_body (work_id)")
    }

    private func createBookmarkTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS bookmark (
                work_id INTEGER NOT NULL,
                chapter_id INTEGER NOT NULL,
                start_offset INTEGER NOT NULL,
                end_offset INTEGER NOT NULL,
                created_at REAL NOT NULL,
                PRIMARY KEY (work_id, chapter_id, start_offset)
            )
            """
        )
        execute("CREATE INDEX IF NOT EXISTS bookmark_by_work ON bookmark (work_id)")
    }

    private func createPositionTable() {
        execute(
            """
            CREATE TABLE IF NOT EXISTS reading_position (
                work_id INTEGER PRIMARY KEY,
                chapter_id INTEGER NOT NULL,
                character_offset INTEGER NOT NULL,
                updated_at REAL NOT NULL
            )
            """
        )
        execute(
            """
            CREATE TABLE IF NOT EXISTS reported_position (
                work_id INTEGER PRIMARY KEY,
                chapter_id INTEGER NOT NULL,
                chapter_progress REAL NOT NULL
            )
            """
        )
    }

    /// Rebuilds every stored progress figure once, on databases written before the column meant what it
    /// means now.
    ///
    /// The column used to hold whatever the service last reported, raised but never lowered. The service
    /// reports progress through the current chapter when it has no character offset to give, on a
    /// `0…100` scale that was read as `0…1`, so a reader a little way into any chapter was recorded as
    /// having finished the book and could never be recorded as anything else. Nothing that came from
    /// there is worth keeping. What the reader actually did survives in `reading_position`, which the
    /// column is derived from anyway, so it is thrown away and worked out again.
    private func repairProgress() {
        guard userVersion() < 1 else { return }

        execute("UPDATE work SET reading_progress = NULL")

        if let statement = Statement(open(), "SELECT work_id FROM reading_position") {
            var ids: [Int] = []

            while statement.step() { ids.append(statement.integer(0)) }

            for id in ids { recomputeProgress(workId: id) }
        }

        execute("PRAGMA user_version = 1")
    }

    /// Marks every book brought across from Litres as read, once.
    ///
    /// A book bought and brought across is one the reader has already been through, and the app only
    /// started saying so once it had already carried a library over. Runs after `repairProgress`,
    /// which clears every fraction before working it out again from where the reader stopped: the
    /// other way round and this would be undone the moment it was done.
    private func markServiceBooksRead() {
        guard userVersion() < 2 else { return }

        execute(
            """
            UPDATE work SET reading_progress = 1
            WHERE id IN (SELECT work_id FROM local_book WHERE source = 'litres')
            """
        )
        execute("PRAGMA user_version = 2")
    }

    /// Renumbers a series the reader put together by hand, which was filed counting from zero.
    ///
    /// The place a book was given is what the shelf draws as its volume, so every series assembled
    /// before this opened with a book nought. Only the series that start at zero move, and each
    /// moves whole, so the order the reader chose is the order they keep.
    private func countSeriesFromOne() {
        guard userVersion() < 3 else { return }

        execute(
            """
            UPDATE book_series SET sort_order = sort_order + 1
            WHERE series IN (SELECT series FROM book_series GROUP BY series HAVING MIN(sort_order) = 0)
            """
        )
        execute("PRAGMA user_version = 3")
    }

    /// Lets a series stand in the order its own books state, and forgets every order filed before.
    ///
    /// Filing books as a series used to write a place for each of them, so merging two runs looked
    /// like an arrangement the reader had made and stood in front of what the books themselves say.
    /// An order is now written only where one was actually chosen, and the column has to admit that
    /// nothing was: the table is rebuilt to allow it, which clears what was filed under the old rule.
    private func forgetArrangedOrders() {
        guard userVersion() < 4 else { return }

        execute(
            // swiftlint:disable:next line_length
            "CREATE TABLE IF NOT EXISTS book_series_kept (work_id INTEGER PRIMARY KEY, series TEXT NOT NULL, sort_order INTEGER)"
        )
        execute(
            // swiftlint:disable:next line_length
            "INSERT OR REPLACE INTO book_series_kept (work_id, series, sort_order) SELECT work_id, series, NULL FROM book_series"
        )
        execute("DROP TABLE book_series")
        execute("ALTER TABLE book_series_kept RENAME TO book_series")
        execute("PRAGMA user_version = 4")
    }

    /// Drops the chapters kept broken into lines and the places every chapter was measured at.
    ///
    /// A book is cut into pages around the reader now, a page at a time, and nothing reads either back.
    private func dropLayoutCaches() {
        guard userVersion() < 6 else { return }

        execute("DROP TABLE IF EXISTS chapter_column")
        execute("DROP TABLE IF EXISTS chapter_placement")
        execute("PRAGMA user_version = 6")
    }

    func userVersion() -> Int {
        guard let statement = Statement(open(), "PRAGMA user_version") else { return 0 }
        guard statement.step() else { return 0 }

        return statement.integer(0)
    }

    func transaction(_ body: () -> Void) {
        execute("BEGIN IMMEDIATE")
        body()
        execute("COMMIT")
    }

    func execute(_ query: String) {
        guard let database = open() else { return }
        guard sqlite3_exec(database, query, nil, nil, nil) != SQLITE_OK else { return }

        Self.memoir.error("\(safe: String(cString: sqlite3_errmsg(database)))")
    }

    func encode(_ value: some Encodable) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }

        return String(bytes: data, encoding: .utf8)
    }

    func decode<Value: Decodable>(_ type: Value.Type, _ raw: String?) -> Value? {
        guard let raw else { return nil }

        return try? decoder.decode(Value.self, from: Data(raw.utf8))
    }

    private static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// A prepared statement, finalised when it goes out of scope.
    final class Statement {
        private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        private var handle: OpaquePointer?

        init?(_ database: OpaquePointer?, _ query: String) {
            guard let database else { return nil }
            guard
                sqlite3_prepare_v2(database, query, -1, &handle, nil) == SQLITE_OK
            else {
                SQLiteBookStore.memoir.error("\(safe: String(cString: sqlite3_errmsg(database)))")
                return nil
            }
        }

        deinit {
            sqlite3_finalize(handle)
        }

        @discardableResult
        func bind(_ index: Int32, _ value: Int?) -> Bool {
            guard let value else { return sqlite3_bind_null(handle, index) == SQLITE_OK }

            return sqlite3_bind_int64(handle, index, Int64(value)) == SQLITE_OK
        }

        @discardableResult
        func bind(_ index: Int32, _ value: Double?) -> Bool {
            guard let value else { return sqlite3_bind_null(handle, index) == SQLITE_OK }

            return sqlite3_bind_double(handle, index, value) == SQLITE_OK
        }

        @discardableResult
        func bind(_ index: Int32, _ value: String?) -> Bool {
            guard let value else { return sqlite3_bind_null(handle, index) == SQLITE_OK }

            return sqlite3_bind_text(handle, index, value, -1, Self.transient) == SQLITE_OK
        }

        @discardableResult
        func bind(_ index: Int32, _ value: Data?) -> Bool {
            guard let value else { return sqlite3_bind_null(handle, index) == SQLITE_OK }

            return value.withUnsafeBytes { bytes in
                sqlite3_bind_blob(handle, index, bytes.baseAddress, Int32(bytes.count), Self.transient) == SQLITE_OK
            }
        }

        /// True when the step produced a row.
        func step() -> Bool { sqlite3_step(handle) == SQLITE_ROW }

        func execute() { _ = sqlite3_step(handle) }

        func reset() {
            sqlite3_reset(handle)
            sqlite3_clear_bindings(handle)
        }

        func integer(_ column: Int32) -> Int { Int(sqlite3_column_int64(handle, column)) }

        func number(_ column: Int32) -> Double? {
            guard sqlite3_column_type(handle, column) != SQLITE_NULL else { return nil }

            return sqlite3_column_double(handle, column)
        }

        func date(_ column: Int32) -> Date? {
            guard sqlite3_column_type(handle, column) != SQLITE_NULL else { return nil }

            return Date(timeIntervalSince1970: sqlite3_column_double(handle, column))
        }

        func data(_ column: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(handle, column) else { return nil }

            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(handle, column)))
        }

        func string(_ column: Int32) -> String? {
            guard let raw = sqlite3_column_text(handle, column) else { return nil }

            return String(cString: raw)
        }
    }
}
