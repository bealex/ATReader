//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import Foundation

/// Something about where the reader is in a book that changed on this device.
public enum ReadingChange: Sendable, Hashable {
    case position(workId: Int)
    case bookmark(BookmarkPlace)
    case bookmarkRemoved(BookmarkPlace)
    case state(workId: Int)
}

/// Where a bookmark stands, which is all that names one.
public struct BookmarkPlace: Sendable, Hashable {
    public let workId: Int
    public let chapterId: Int
    public let startOffset: Int

    public init(workId: Int, chapterId: Int, startOffset: Int) {
        self.workId = workId
        self.chapterId = chapterId
        self.startOffset = startOffset
    }

    public init(_ bookmark: Bookmark) {
        self.init(workId: bookmark.workId, chapterId: bookmark.chapterId, startOffset: bookmark.startOffset)
    }
}

/// What the reader has said about a book beyond where they stand in it.
public struct ReadingState: Sendable, Equatable {
    public var isReadToTheEnd: Bool
    public var isFiledFinished: Bool
    public var readAt: Date?
    public var takenDownAt: Date?
    public var putAwayAt: Date?
    /// When any of the above last changed, which is what settles two devices disagreeing.
    public var changedAt: Date

    public init(
        isReadToTheEnd: Bool,
        isFiledFinished: Bool,
        readAt: Date?,
        takenDownAt: Date?,
        putAwayAt: Date?,
        changedAt: Date
    ) {
        self.isReadToTheEnd = isReadToTheEnd
        self.isFiledFinished = isFiledFinished
        self.readAt = readAt
        self.takenDownAt = takenDownAt
        self.putAwayAt = putAwayAt
        self.changedAt = changedAt
    }
}

extension SQLiteBookStore {
    func createCloudTables() {
        execute("CREATE TABLE IF NOT EXISTS cloud_value (key TEXT PRIMARY KEY, value BLOB NOT NULL)")
        execute("CREATE TABLE IF NOT EXISTS cloud_book (work_id INTEGER PRIMARY KEY)")

        if !columns(of: "work").contains("state_changed_at") {
            execute("ALTER TABLE work ADD COLUMN state_changed_at REAL")
        }
    }

    func tell(_ change: ReadingChange) {
        guard !isTakingRemoteChange else { return }

        readingChangeSink.yield(change)
    }

    func stateChanged(workId: Int) {
        guard !isTakingRemoteChange else { return }

        if let statement = Statement(open(), "UPDATE work SET state_changed_at = ? WHERE id = ?") {
            statement.bind(1, Date.now.timeIntervalSince1970)
            statement.bind(2, workId)
            statement.execute()
        }

        tell(.state(workId: workId))
    }

    private func quietly<Result>(_ body: () -> Result) -> Result {
        isTakingRemoteChange = true

        defer { isTakingRemoteChange = false }

        return body()
    }

    // MARK: - What another device did

    /// Takes a position read on another device, where it is newer than this device's own. True where it was.
    @discardableResult
    public func takeRemote(position: ReadingPosition) -> Bool {
        let mine = self.position(workId: position.workId)

        if let mine, !Self.isLater(position.updatedAt, than: mine.updatedAt) { return false }

        quietly { store(position: position) }
        return true
    }

    public func takeRemote(bookmark: Bookmark) {
        quietly { store(bookmark: bookmark) }
    }

    public func takeRemoteRemoval(of place: BookmarkPlace) {
        guard let mark = bookmark(at: place) else { return }

        quietly { remove(bookmark: mark) }
    }

    /// Takes what another device says about a book, where it said it later than this one. True where it was.
    @discardableResult
    public func takeRemote(state: ReadingState, workId: Int) -> Bool {
        guard
            let mine = readingState(workId: workId),
            Self.isLater(state.changedAt, than: mine.changedAt)
        else { return false }

        quietly {
            let query = """
                UPDATE work SET read_at = ?, taken_down_at = ?, put_away_at = ?, state_changed_at = ? WHERE id = ?
                """

            if let statement = Statement(open(), query) {
                statement.bind(1, state.readAt?.timeIntervalSince1970)
                statement.bind(2, state.takenDownAt?.timeIntervalSince1970)
                statement.bind(3, state.putAwayAt?.timeIntervalSince1970)
                statement.bind(4, state.changedAt.timeIntervalSince1970)
                statement.bind(5, workId)
                statement.execute()
            }

            if state.isReadToTheEnd != mine.isReadToTheEnd {
                if state.isReadToTheEnd {
                    store(progress: 1, workId: workId, dated: false)
                } else {
                    execute("UPDATE work SET reading_progress = NULL WHERE id = \(workId)")
                    recomputeProgress(workId: workId)
                }
            }

            if state.isFiledFinished != mine.isFiledFinished, var summary = book(id: workId)?.summary {
                summary.libraryState = state.isFiledFinished ? .finished : .reading
                store(books: [ summary ])
            }
        }

        return true
    }

    /// A date read back from a column has lost what a double can't carry, so a millisecond is the same moment.
    private static func isLater(_ date: Date, than other: Date) -> Bool {
        date.timeIntervalSince(other) > 0.001
    }

    // MARK: - What this device holds

    public func bookmark(at place: BookmarkPlace) -> Bookmark? {
        bookmarks(workId: place.workId).first { $0.chapterId == place.chapterId && $0.startOffset == place.startOffset }
    }

    /// Nothing for a book this device has no row for.
    public func readingState(workId: Int) -> ReadingState? {
        let query = """
            SELECT reading_progress, library_state, read_at, taken_down_at, put_away_at, state_changed_at
            FROM work WHERE id = ?
            """

        guard let statement = Statement(open(), query) else { return nil }

        statement.bind(1, workId)

        guard statement.step() else { return nil }

        return ReadingState(
            isReadToTheEnd: (statement.number(0) ?? 0) >= 1,
            isFiledFinished: statement.string(1) == BookShelf.finished.rawValue,
            readAt: statement.date(2),
            takenDownAt: statement.date(3),
            putAwayAt: statement.date(4),
            changedAt: statement.date(5) ?? .distantPast
        )
    }

    /// Every book the reader has a place in and hasn't read to its end, or moved in within `days`.
    public func booksInPlay(movedWithin days: Int = 7) -> [Int] {
        let query = """
            SELECT p.work_id FROM reading_position p LEFT JOIN work w ON w.id = p.work_id
            WHERE COALESCE(w.reading_progress, 0) < 1 OR p.updated_at > ?
            """

        guard let statement = Statement(open(), query) else { return [] }

        statement.bind(1, Date.now.addingTimeInterval(-Double(days) * 86400).timeIntervalSince1970)

        var found: [Int] = []

        while statement.step() { found.append(statement.integer(0)) }

        return found
    }

    // MARK: - The sync's own bookkeeping

    /// The books whose reading is kept in the cloud.
    public func cloudBooks() -> Set<Int> {
        guard let statement = Statement(open(), "SELECT work_id FROM cloud_book") else { return [] }

        var found: Set<Int> = []

        while statement.step() { found.insert(statement.integer(0)) }

        return found
    }

    public func addCloudBook(workId: Int) {
        guard let statement = Statement(open(), "INSERT OR IGNORE INTO cloud_book (work_id) VALUES (?)") else { return }

        statement.bind(1, workId)
        statement.execute()
    }

    public func cloudValue(for key: String) -> Data? {
        guard let statement = Statement(open(), "SELECT value FROM cloud_value WHERE key = ?") else { return nil }

        statement.bind(1, key)

        return statement.step() ? statement.data(0) : nil
    }

    /// Every value whose key begins with `prefix`, by key.
    public func cloudValues(prefixed prefix: String) -> [String: Data] {
        let query = "SELECT key, value FROM cloud_value WHERE key >= ? AND key < ?"

        guard let statement = Statement(open(), query) else { return [:] }

        statement.bind(1, prefix)
        statement.bind(2, prefix + "\u{10FFFF}")

        var found: [String: Data] = [:]

        while statement.step() {
            if let key = statement.string(0), let value = statement.data(1) { found[key] = value }
        }

        return found
    }

    /// Keeps a value, or forgets it where `value` is nothing.
    public func store(cloudValue value: Data?, for key: String) {
        let query =
            value == nil
            ? "DELETE FROM cloud_value WHERE key = ?"
            : "INSERT OR REPLACE INTO cloud_value (key, value) VALUES (?, ?)"

        guard let statement = Statement(open(), query) else { return }

        statement.bind(1, key)

        if let value { statement.bind(2, value) }

        statement.execute()
    }

    /// Forgets everything the sync kept, for an account that is no longer this device's.
    public func forgetCloud() {
        transaction {
            execute("DELETE FROM cloud_value")
            execute("DELETE FROM cloud_book")
        }
    }
}
