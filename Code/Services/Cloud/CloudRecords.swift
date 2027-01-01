//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import CloudKit
import Foundation

/// What one record in the reading zone stands for, and the name it goes under: `position.-8123000000`.
enum CloudName: Hashable, Sendable {
    case book(Int)
    case position(Int)
    case state(Int)
    case bookmark(BookmarkPlace)

    static let zone = CKRecordZone.ID(zoneName: "Reading")

    init?(_ name: String) {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let numbers = parts.dropFirst().compactMap(Int.init)

        guard numbers.count == parts.count - 1, let workId = numbers.first else { return nil }

        switch (parts[0], numbers.count) {
            case ("book", 1): self = .book(workId)
            case ("position", 1): self = .position(workId)
            case ("state", 1): self = .state(workId)
            case ("mark", 3):
                self = .bookmark(BookmarkPlace(workId: workId, chapterId: numbers[1], startOffset: numbers[2]))
            default: return nil
        }
    }

    init?(_ id: CKRecord.ID) {
        guard id.zoneID == Self.zone else { return nil }

        self.init(id.recordName)
    }

    var name: String {
        switch self {
            case let .book(workId): "book.\(workId)"
            case let .position(workId): "position.\(workId)"
            case let .state(workId): "state.\(workId)"
            case let .bookmark(place): "mark.\(place.workId).\(place.chapterId).\(place.startOffset)"
        }
    }

    var recordType: CKRecord.RecordType {
        switch self {
            case .book: "Book"
            case .position: "Position"
            case .state: "State"
            case .bookmark: "Bookmark"
        }
    }

    var recordID: CKRecord.ID { CKRecord.ID(recordName: name, zoneID: Self.zone) }

    var workId: Int {
        switch self {
            case let .book(workId), let .position(workId), let .state(workId): workId
            case let .bookmark(place): place.workId
        }
    }
}

/// A book as the cloud names it: enough for another device to fetch or install the same one.
struct CloudBook: Codable, Sendable, Equatable {
    let workId: Int
    /// `service`, or the `BookSource` a local book came from.
    let source: String
    let fingerprint: String?
    let sourceId: String?
    let sourceUpdatedAt: Date?
    let archiveHash: String?

    static let service = "service"

    var isService: Bool { source == Self.service }
}

/// Values to and from a record's fields. A field another build doesn't know is left where it is.
enum CloudFields {
    static func write(_ position: ReadingPosition, into record: CKRecord) {
        record["workId"] = position.workId
        record["chapterId"] = position.chapterId
        record["offset"] = position.characterOffset
        record["updatedAt"] = position.updatedAt
    }

    static func position(from record: CKRecord) -> ReadingPosition? {
        guard
            let workId = record["workId"] as? Int,
            let chapterId = record["chapterId"] as? Int,
            let offset = record["offset"] as? Int,
            let updatedAt = record["updatedAt"] as? Date
        else { return nil }

        return ReadingPosition(workId: workId, chapterId: chapterId, characterOffset: offset, updatedAt: updatedAt)
    }

    static func write(_ state: ReadingState, workId: Int, into record: CKRecord) {
        record["workId"] = workId
        record["readToTheEnd"] = state.isReadToTheEnd
        record["filedFinished"] = state.isFiledFinished
        record["readAt"] = state.readAt
        record["takenDownAt"] = state.takenDownAt
        record["putAwayAt"] = state.putAwayAt
        record["changedAt"] = state.changedAt
    }

    static func state(from record: CKRecord) -> ReadingState? {
        guard let changedAt = record["changedAt"] as? Date else { return nil }

        return ReadingState(
            isReadToTheEnd: record["readToTheEnd"] as? Bool ?? false,
            isFiledFinished: record["filedFinished"] as? Bool ?? false,
            readAt: record["readAt"] as? Date,
            takenDownAt: record["takenDownAt"] as? Date,
            putAwayAt: record["putAwayAt"] as? Date,
            changedAt: changedAt
        )
    }

    static func write(_ mark: Bookmark, into record: CKRecord) {
        record["workId"] = mark.workId
        record["chapterId"] = mark.chapterId
        record["startOffset"] = mark.startOffset
        record["endOffset"] = mark.endOffset
        record["text"] = mark.text
        record["occurrence"] = mark.occurrence
        record["pageStart"] = mark.pageStart
        record["lineOnPage"] = mark.lineOnPage
        record["createdAt"] = mark.createdAt
    }

    static func bookmark(from record: CKRecord) -> Bookmark? {
        guard
            let workId = record["workId"] as? Int,
            let chapterId = record["chapterId"] as? Int,
            let startOffset = record["startOffset"] as? Int,
            let endOffset = record["endOffset"] as? Int,
            let createdAt = record["createdAt"] as? Date
        else { return nil }

        return Bookmark(
            workId: workId,
            chapterId: chapterId,
            startOffset: startOffset,
            endOffset: endOffset,
            text: record["text"] as? String,
            occurrence: record["occurrence"] as? Int ?? 0,
            pageStart: record["pageStart"] as? Int,
            lineOnPage: record["lineOnPage"] as? Int,
            createdAt: createdAt
        )
    }

    /// - Parameter file: the book's kept file, which a local book needs on the other side to be installed.
    static func write(_ book: CloudBook, file: URL?, into record: CKRecord) {
        record["workId"] = book.workId
        record["source"] = book.source
        record["fingerprint"] = book.fingerprint
        record["sourceId"] = book.sourceId
        record["sourceUpdatedAt"] = book.sourceUpdatedAt
        record["archiveHash"] = book.archiveHash
        record["file"] = file.map(CKAsset.init(fileURL:))
    }

    static func book(from record: CKRecord) -> (book: CloudBook, file: URL?)? {
        guard let workId = record["workId"] as? Int, let source = record["source"] as? String else { return nil }

        let book = CloudBook(
            workId: workId,
            source: source,
            fingerprint: record["fingerprint"] as? String,
            sourceId: record["sourceId"] as? String,
            sourceUpdatedAt: record["sourceUpdatedAt"] as? Date,
            archiveHash: record["archiveHash"] as? String
        )

        return (book, (record["file"] as? CKAsset)?.fileURL)
    }

    // MARK: - What the server last said about a record

    static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)

        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }

        coder.requiresSecureCoding = true

        defer { coder.finishDecoding() }

        return CKRecord(coder: coder)
    }
}
