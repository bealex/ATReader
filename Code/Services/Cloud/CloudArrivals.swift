//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import AuthorToday
import AuthorTodayBooks
import BookKit
import BookStorage
import Foundation
import Memoirs

/// Puts a book another device is reading onto this device's shelf.
@MainActor
enum CloudArrivals {
    private static let memoir = TracedMemoir(label: "cloud.arrivals", memoir: AppMemoir.root)

    /// True where the book is on the shelf now, or is past being put there.
    static func take(_ book: CloudBook, session: SessionStore, store: SQLiteBookStore = .shared) async -> Bool {
        let landed = book.isService
            ? await fetch(book.workId, session: session, store: store)
            : await install(book, store: store)

        if landed { BookInbox.shared.libraryChanged() }

        return landed
    }

    /// Adds a service book to the library, here and on the service.
    private static func fetch(_ workId: Int, session: SessionStore, store: SQLiteBookStore) async -> Bool {
        if let held = await store.book(id: workId)?.summary, held.libraryState.map({ $0 != BookShelf.none }) ?? false {
            return true
        }

        guard session.isSignedIn else { return false }

        do {
            var book = Book(try await session.client.workDetails(id: workId))

            try await session.client.updateLibraryState(workIds: [ workId ], state: .reading)
            book.libraryState = .reading
            await store.store(book: book)
            return true
        } catch {
            memoir.error("could not fetch a synced book: \(safe: String(describing: error))")
            return false
        }
    }

    /// Installs a local book from the file that came with it, under the number it has everywhere.
    private static func install(_ book: CloudBook, store: SQLiteBookStore) async -> Bool {
        guard let data = LocalBookFiles.keptFile(workId: book.workId) else { return false }

        do {
            let read = try await BookImporting.read(data)
            let installed = await BookImporting.install(
                read,
                origin: BookOrigin(
                    source: BookSource(rawValue: book.source) ?? .file,
                    sourceId: book.sourceId,
                    updatedAt: book.sourceUpdatedAt,
                    archiveHash: book.archiveHash,
                    fingerprint: book.fingerprint
                ),
                store: store
            )

            if installed.id != book.workId {
                memoir.error("a synced book landed under \(safe: installed.id) rather than \(safe: book.workId)")
            }

            return true
        } catch {
            memoir.error("could not install a synced book: \(safe: String(describing: error))")
            return false
        }
    }
}
