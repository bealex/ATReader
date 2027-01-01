//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import CloudKit
import Foundation
import SQLite3
import Testing

@testable import Bookhold

/// Two devices keep one book under one number, and what one says about it reaches the other unchanged.
struct CloudSyncTests {
    private static func file() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("library.sqlite")
    }

    private static func book(id: Int) -> Book {
        Book(id: id, title: "Книга", authorLine: "Автор", coverURL: nil, annotation: nil, isFinished: true, libraryState: .reading)
    }

    // MARK: - Numbering

    @Test
    func movesABookNumberedByCountingOntoItsSharedNumber() async throws {
        let url = try Self.file()
        let old = BookNumbering.workId(sequence: 3)
        let shared = BookNumbering.workId(fingerprint: "fb2:id:counted|Книга|Автор")
        let before = SQLiteBookStore(fileURL: url)

        await before.store(book: Self.book(id: old))
        await before.store(
            chapters: [ 0, 1 ].map {
                BookChapter(id: old - $0 - 1, workId: old, title: nil, sortOrder: $0, textLength: 100)
            },
            workId: old
        )
        await before.store(
            body: ChapterBody(id: old - 2, title: nil, html: "<img src=\"\(-old)/plate.png\">", lastModificationTime: nil),
            workId: old
        )
        await before.store(position: .init(workId: old, chapterId: old - 2, characterOffset: 40, updatedAt: .now))
        await before.store(bookmark: Bookmark(workId: old, chapterId: old - 1, startOffset: 7, endOffset: 30, createdAt: .now))
        await before.close()
        try Self.execute(
            "INSERT INTO local_book (work_id, fingerprint, imported_at) VALUES (\(old), 'fb2:id:counted|Книга|Автор', 0)",
            in: url
        )

        let after = SQLiteBookStore(fileURL: url)

        #expect(await after.book(id: old) == nil)
        #expect(await after.book(id: shared)?.summary.id == shared)
        #expect(await after.localBook(workId: shared)?.fingerprint == "fb2:id:counted|Книга|Автор")
        #expect(await after.chapters(workId: shared).map(\.id) == [ shared - 1, shared - 2 ])
        #expect(await after.body(workId: shared, chapterId: shared - 2)?.html == "<img src=\"\(-shared)/plate.png\">")
        #expect(await after.position(workId: shared)?.chapterId == shared - 2)
        #expect(await after.position(workId: shared)?.characterOffset == 40)
        #expect(await after.bookmarks(workId: shared).map(\.chapterId) == [ shared - 1 ])
    }

    @Test
    func importsABookUnderItsSharedNumber() async throws {
        let store = SQLiteBookStore(fileURL: try Self.file())

        #expect(await store.localBookId(fingerprint: "md:name:Проба|Автор") == BookNumbering.workId(fingerprint: "md:name:Проба|Автор"))
    }

    // MARK: - Another device's changes

    @Test
    func takesAnotherDevicesPositionOnlyWhereItIsNewer() async throws {
        let store = SQLiteBookStore(fileURL: try Self.file())
        let now = Date.now

        await store.store(position: .init(workId: 5, chapterId: 50, characterOffset: 100, updatedAt: now))

        #expect(!(await store.takeRemote(position: .init(workId: 5, chapterId: 50, characterOffset: 10, updatedAt: now - 60))))
        #expect(await store.position(workId: 5)?.characterOffset == 100)
        #expect(await store.takeRemote(position: .init(workId: 5, chapterId: 51, characterOffset: 3, updatedAt: now + 60)))
        #expect(await store.position(workId: 5)?.chapterId == 51)
    }

    /// What arrived from the cloud is not this device's news, or every device would send it back.
    @Test
    func tellsOnlyOfItsOwnChanges() async throws {
        let store = SQLiteBookStore(fileURL: try Self.file())
        var changes = store.readingChanges.makeAsyncIterator()

        await store.takeRemote(position: .init(workId: 5, chapterId: 50, characterOffset: 1, updatedAt: .now))
        await store.takeRemote(bookmark: Bookmark(workId: 5, chapterId: 50, startOffset: 1, endOffset: 9, createdAt: .now))
        await store.store(position: .init(workId: 6, chapterId: 60, characterOffset: 1, updatedAt: .now))

        #expect(await changes.next() == .position(workId: 6))
    }

    @Test
    func takesAnotherDevicesFinishedBook() async throws {
        let store = SQLiteBookStore(fileURL: try Self.file())

        await store.store(book: Self.book(id: 7))

        let read = Date(timeIntervalSince1970: 1_800_000_000)
        let state = ReadingState(
            isReadToTheEnd: true,
            isFiledFinished: true,
            readAt: read,
            takenDownAt: nil,
            putAwayAt: read,
            changedAt: .now + 60
        )

        #expect(await store.takeRemote(state: state, workId: 7))

        let taken = try #require(await store.readingState(workId: 7))

        #expect(taken.isReadToTheEnd)
        #expect(taken.isFiledFinished)
        #expect(taken.readAt == read)
        #expect(taken.putAwayAt == read)
        // Older than what it now holds, so it changes nothing.
        #expect(!(await store.takeRemote(state: state, workId: 7)))
    }

    // MARK: - Records

    @Test
    func namesEveryRecordSoItReadsBack() {
        let names: [CloudName] = [
            .book(-8_123_000_000),
            .position(42),
            .state(-1_000_000),
            .bookmark(BookmarkPlace(workId: -2_000_000, chapterId: -2_000_003, startOffset: 120)),
        ]

        for name in names {
            #expect(CloudName(name.recordID) == name)
        }

        #expect(CloudName("mark.1.2") == nil)
        #expect(CloudName("position.x") == nil)
    }

    @Test
    func carriesABookmarkThroughARecord() throws {
        let mark = Bookmark(
            workId: -3_000_000,
            chapterId: -3_000_002,
            startOffset: 15,
            endOffset: 400,
            text: "слова",
            occurrence: 2,
            pageStart: 10,
            lineOnPage: 1,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let name = CloudName.bookmark(BookmarkPlace(mark))
        let record = CKRecord(recordType: name.recordType, recordID: name.recordID)

        CloudFields.write(mark, into: record)

        #expect(CloudFields.bookmark(from: record) == mark)
    }

    @Test
    func keepsWhatTheServerSaidAboutARecord() throws {
        let name = CloudName.position(9)
        let record = CKRecord(recordType: name.recordType, recordID: name.recordID)
        let kept = try #require(CloudFields.record(fromSystemFields: CloudFields.systemFields(of: record)))

        #expect(kept.recordID == record.recordID)
        #expect(kept.recordType == record.recordType)
    }

    private static func execute(_ query: String, in url: URL) throws {
        var database: OpaquePointer?

        defer { sqlite3_close(database) }

        try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, query, nil, nil, nil) == SQLITE_OK)
    }
}
