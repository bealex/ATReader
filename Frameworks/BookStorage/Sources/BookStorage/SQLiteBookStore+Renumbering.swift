//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import Foundation

extension SQLiteBookStore {
    /// Moves every book this device numbered by counting onto the id its fingerprint works out to.
    ///
    /// Rows move in one transaction and the files after it; `renumbered_book` remembers each move until
    /// its files have followed, so a launch cut short between the two finishes the job on the next one.
    func renumberCountedBooks() {
        execute("CREATE TABLE IF NOT EXISTS renumbered_book (old_id INTEGER PRIMARY KEY, new_id INTEGER NOT NULL)")

        for record in localBooks() where !BookNumbering.isShared(record.workId) {
            move(record.workId, to: freeWorkId(for: record.fingerprint))
        }

        for (old, new) in pendingFileMoves() {
            LocalBookFiles.move(from: old, to: new)

            execute("DELETE FROM renumbered_book WHERE old_id = \(old)")
        }
    }

    private func move(_ old: Int, to new: Int) {
        let shift = new - old
        let oldSource = "src=\"\(-old)/"
        let newSource = "src=\"\(-new)/"

        transaction {
            execute(
                """
                UPDATE chapter SET id = id + \(shift), work_id = \(new),
                    payload = json_set(payload, '$.id', id + \(shift), '$.workId', \(new))
                WHERE work_id = \(old)
                """
            )
            execute(
                """
                UPDATE chapter_body SET chapter_id = chapter_id + \(shift), work_id = \(new),
                    html = replace(html, '\(oldSource)', '\(newSource)')
                WHERE work_id = \(old)
                """
            )
            // Prepared text is made again from the body, which is cheaper than finding the ids inside it.
            execute("DELETE FROM chapter_content WHERE work_id = \(old)")

            for table in [ "bookmark", "reading_position", "reported_position" ] {
                execute(
                    "UPDATE \(table) SET work_id = \(new), chapter_id = chapter_id + \(shift) WHERE work_id = \(old)"
                )
            }

            for table in [ "local_book", "book_series_override", "book_shape", "series_seen" ] {
                execute("UPDATE \(table) SET work_id = \(new) WHERE work_id = \(old)")
            }

            execute("UPDATE work SET id = \(new), payload = json_set(payload, '$.id', \(new)) WHERE id = \(old)")
            execute("INSERT OR REPLACE INTO renumbered_book (old_id, new_id) VALUES (\(old), \(new))")
        }

        Self.memoir.info("renumbered a local book from \(safe: old) to \(safe: new)")
    }

    private func pendingFileMoves() -> [(Int, Int)] {
        guard let statement = Statement(open(), "SELECT old_id, new_id FROM renumbered_book") else { return [] }

        var found: [(Int, Int)] = []

        while statement.step() { found.append((statement.integer(0), statement.integer(1))) }

        return found
    }
}

extension LocalBookFiles {
    /// Moves a book's kept file, cover and pictures from one id to another, leaving whatever is already there.
    static func move(from old: Int, to new: Int) {
        let files = FileManager.default
        let pairs = [
            (fileURL(workId: old), fileURL(workId: new)),
            (coverURL(workId: old), coverURL(workId: new)),
            (imagesDirectory(workId: old), imagesDirectory(workId: new)),
        ]

        for (source, target) in pairs
        where files.fileExists(atPath: source.path) && !files.fileExists(atPath: target.path) {
            try? files.moveItem(at: source, to: target)
        }
    }
}
