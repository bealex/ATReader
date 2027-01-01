//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookKit
import BookStorage
import CloudKit
import Foundation
import Memoirs
import UIKit

/// Keeps the books being read, where the reader is in them and what they marked, the same on every
/// device signed in to one iCloud account.
///
/// One record per book, position, state and bookmark in a zone of the private database. A book joins
/// the first time the reader moves in it and stays after it is finished.
actor CloudSync: CKSyncEngineDelegate {
    static let shared = CloudSync()

    /// Installs a book another device is reading. True where it is on the shelf now.
    typealias Arrival = @Sendable (CloudBook) async -> Bool

    private let store: SQLiteBookStore
    private var engine: CKSyncEngine?
    private var container: CKContainer?
    private var arrive: Arrival?
    private var cloudBooks: Set<Int> = []

    private let memoir = TracedMemoir(label: "cloud", memoir: AppMemoir.root)

    private static let engineKey = "engine"
    private static let fieldsPrefix = "fields."
    private static let arrivalPrefix = "arrival."

    init(store: SQLiteBookStore = .shared) {
        self.store = store
    }

    /// The container the build was signed for, or nothing for a build without iCloud.
    static var containerIdentifier: String? {
        let named = Bundle.main.object(forInfoDictionaryKey: "BookholdCloudContainer") as? String

        return named?.isEmpty == false ? named : nil
    }

    /// Starts syncing, once a launch.
    func start(container identifier: String, arrive: @escaping Arrival) async {
        guard engine == nil else { return }

        self.arrive = arrive
        container = CKContainer(identifier: identifier)
        cloudBooks = await store.cloudBooks()
        await makeEngine()

        Task { await self.listen() }
        await arriveAgain()
    }

    /// Asks the cloud what changed, for an app coming back to the screen.
    func fetch() async {
        do {
            try await engine?.fetchChanges()
        } catch {
            memoir.error("fetch failed: \(safe: String(describing: error))")
        }
    }

    /// Sends what is waiting, for an app leaving the screen.
    func send() async {
        do {
            try await engine?.sendChanges()
        } catch {
            memoir.error("send failed: \(safe: String(describing: error))")
        }
    }

    private func makeEngine() async {
        guard let container else { return }

        let saved = await store.cloudValue(for: Self.engineKey).flatMap {
            try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
        }
        let configuration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: saved,
            delegate: self
        )
        let engine = CKSyncEngine(configuration)

        self.engine = engine

        guard saved == nil else { return }

        engine.state.add(pendingDatabaseChanges: [ .saveZone(CKRecordZone(zoneID: CloudName.zone)) ])

        for workId in await store.booksInPlay() { await join(workId) }

        memoir.info("started afresh with \(safe: cloudBooks.count) books")
    }

    // MARK: - This device's changes

    private func listen() async {
        for await change in store.readingChanges { await take(change) }
    }

    private func take(_ change: ReadingChange) async {
        switch change {
            case let .position(workId):
                await join(workId)
                save(.position(workId))
            case let .bookmark(place):
                await join(place.workId)
                save(.bookmark(place))
            case let .bookmarkRemoved(place):
                guard cloudBooks.contains(place.workId) else { return }

                engine?.state.add(pendingRecordZoneChanges: [ .deleteRecord(CloudName.bookmark(place).recordID) ])
            case let .state(workId):
                guard cloudBooks.contains(workId) else { return }

                save(.state(workId))
        }
    }

    /// Puts a book in the cloud with everything about it, the first time it is read.
    private func join(_ workId: Int) async {
        guard !cloudBooks.contains(workId) else { return }

        cloudBooks.insert(workId)
        await store.addCloudBook(workId: workId)

        var names: [CloudName] = [ .book(workId), .state(workId), .position(workId) ]

        names += await store.bookmarks(workId: workId).map { .bookmark(BookmarkPlace($0)) }

        for name in names { save(name) }
    }

    private func save(_ name: CloudName) {
        engine?.state.add(pendingRecordZoneChanges: [ .saveRecord(name.recordID) ])
    }

    // MARK: - CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
            case let .stateUpdate(update):
                await store.store(cloudValue: try? JSONEncoder().encode(update.stateSerialization), for: Self.engineKey)
            case let .accountChange(change):
                await accountChanged(change)
            case let .fetchedDatabaseChanges(changes):
                if changes.deletions.contains(where: { $0.zoneID == CloudName.zone }) { await zoneWasDeleted() }
            case let .fetchedRecordZoneChanges(changes):
                await take(changes)
            case let .sentRecordZoneChanges(sent):
                await take(sent)
            default:
                break
        }
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }

        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { id in
            await self.record(for: id)
        }
    }

    /// The record to send for a name, as the store has it now; nothing for one whose subject is gone.
    private func record(for id: CKRecord.ID) async -> CKRecord? {
        guard let name = CloudName(id) else { return nil }

        let record =
            await store.cloudValue(for: Self.fieldsPrefix + name.name).flatMap(CloudFields.record(fromSystemFields:))
            ?? CKRecord(recordType: name.recordType, recordID: id)

        switch name {
            case let .position(workId):
                guard let position = await store.position(workId: workId) else { return nil }

                CloudFields.write(position, into: record)
            case let .state(workId):
                guard let state = await store.readingState(workId: workId) else { return nil }

                CloudFields.write(state, workId: workId, into: record)
            case let .bookmark(place):
                guard let mark = await store.bookmark(at: place) else { return nil }

                CloudFields.write(mark, into: record)
            case let .book(workId):
                guard let book = await cloudBook(workId) else { return nil }

                let file = LocalBookFiles.hasKeptFile(workId: workId) ? LocalBookFiles.fileURL(workId: workId) : nil

                CloudFields.write(book, file: book.isService ? nil : file, into: record)
        }

        return record
    }

    private func cloudBook(_ workId: Int) async -> CloudBook? {
        guard
            BookNumbering.isLocal(workId)
        else {
            return CloudBook(
                workId: workId,
                source: CloudBook.service,
                fingerprint: nil,
                sourceId: nil,
                sourceUpdatedAt: nil,
                archiveHash: nil
            )
        }
        guard let held = await store.localBook(workId: workId) else { return nil }

        return CloudBook(
            workId: workId,
            source: held.source.rawValue,
            fingerprint: held.fingerprint,
            sourceId: held.sourceId,
            sourceUpdatedAt: held.sourceUpdatedAt,
            archiveHash: held.archiveHash
        )
    }

    // MARK: - Other devices' changes

    private func take(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) async {
        let records = changes.modifications.map(\.record)
        // A book goes first, so its position and marks land on a shelf that already holds it.
        let ordered = records.filter { $0.recordType == "Book" } + records.filter { $0.recordType != "Book" }
        var moved = false

        for record in ordered {
            moved = await take(record) || moved
        }

        for deletion in changes.deletions {
            guard case let .bookmark(place)? = CloudName(deletion.recordID) else { continue }

            await store.store(cloudValue: nil, for: Self.fieldsPrefix + CloudName.bookmark(place).name)
            await store.takeRemoteRemoval(of: place)
            moved = true
        }

        if moved { await MainActor.run { BookInbox.shared.libraryChanged() } }
    }

    /// Takes one record from the server. True where it moved something on this device.
    @discardableResult
    private func take(_ record: CKRecord) async -> Bool {
        guard let name = CloudName(record.recordID) else { return false }

        await store.store(cloudValue: CloudFields.systemFields(of: record), for: Self.fieldsPrefix + name.name)

        if !cloudBooks.contains(name.workId) {
            cloudBooks.insert(name.workId)
            await store.addCloudBook(workId: name.workId)
        }

        switch name {
            case .position:
                guard let position = CloudFields.position(from: record) else { return false }

                return await store.takeRemote(position: position)
            case let .state(workId):
                guard let state = CloudFields.state(from: record) else { return false }

                return await store.takeRemote(state: state, workId: workId)
            case .bookmark:
                guard let mark = CloudFields.bookmark(from: record) else { return false }

                await store.takeRemote(bookmark: mark)
                return true
            case .book:
                guard let found = CloudFields.book(from: record) else { return false }

                return await arrive(found.book, file: found.file)
        }
    }

    /// Keeps what a book needs to be installed until it has been, so a failed attempt is tried again.
    private func arrive(_ book: CloudBook, file: URL?) async -> Bool {
        if !book.isService {
            guard await store.localBook(workId: book.workId) == nil else { return false }

            // The asset's file is the engine's and goes once this event is handled.
            if let file, !LocalBookFiles.hasKeptFile(workId: book.workId) {
                try? FileManager.default.copyItem(at: file, to: LocalBookFiles.fileURL(workId: book.workId))
            }
        }

        await store.store(cloudValue: try? JSONEncoder().encode(book), for: Self.arrivalPrefix + "\(book.workId)")
        return await install(book)
    }

    private func arriveAgain() async {
        for data in await store.cloudValues(prefixed: Self.arrivalPrefix).values {
            guard let book = try? JSONDecoder().decode(CloudBook.self, from: data) else { continue }

            await install(book)
        }
    }

    @discardableResult
    private func install(_ book: CloudBook) async -> Bool {
        let key = Self.arrivalPrefix + "\(book.workId)"

        // A book whose file never came has nothing to install from, now or later.
        guard
            book.isService || LocalBookFiles.hasKeptFile(workId: book.workId)
        else {
            await store.store(cloudValue: nil, for: key)
            return false
        }
        guard let arrive, await arrive(book) else { return false }

        await store.store(cloudValue: nil, for: key)
        return true
    }

    // MARK: - What became of what was sent

    private func take(_ sent: CKSyncEngine.Event.SentRecordZoneChanges) async {
        for record in sent.savedRecords {
            guard let name = CloudName(record.recordID) else { continue }

            await store.store(cloudValue: CloudFields.systemFields(of: record), for: Self.fieldsPrefix + name.name)
        }

        for id in sent.deletedRecordIDs {
            guard let name = CloudName(id) else { continue }

            await store.store(cloudValue: nil, for: Self.fieldsPrefix + name.name)
        }

        var moved = false

        for failure in sent.failedRecordSaves {
            moved = await recover(failure) || moved
        }

        if moved { await MainActor.run { BookInbox.shared.libraryChanged() } }
    }

    /// Settles a save the server refused. True where that moved something on this device.
    private func recover(_ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave) async -> Bool {
        guard let name = CloudName(failure.record.recordID) else { return false }

        switch failure.error.code {
            case .serverRecordChanged:
                guard let server = failure.error.serverRecord else { return false }

                // The server's copy is taken where it is newer; where this device's is, it goes again on top.
                let took = await take(server)

                if !took, case .position = name { save(name) }
                if !took, case .state = name { save(name) }

                return took
            case .zoneNotFound:
                engine?.state.add(pendingDatabaseChanges: [ .saveZone(CKRecordZone(zoneID: CloudName.zone)) ])
                await store.store(cloudValue: nil, for: Self.fieldsPrefix + name.name)
                save(name)
            case .unknownItem:
                await store.store(cloudValue: nil, for: Self.fieldsPrefix + name.name)
                save(name)
            default:
                memoir.error("could not save \(safe: name.recordType): \(safe: failure.error.code.rawValue)")
        }

        return false
    }

    // MARK: - Accounts

    private func accountChanged(_ change: CKSyncEngine.Event.AccountChange) async {
        switch change.changeType {
            case .signIn:
                await offerEverything()
            case .switchAccounts:
                await forgetAccount()
                await offerEverything()
            case .signOut:
                await forgetAccount()
            @unknown default:
                break
        }
    }

    private func forgetAccount() async {
        await store.forgetCloud()
        cloudBooks = []
    }

    /// The zone went, as it does when the reader clears the app's data from iCloud: send everything again.
    private func zoneWasDeleted() async {
        for key in await store.cloudValues(prefixed: Self.fieldsPrefix).keys {
            await store.store(cloudValue: nil, for: key)
        }

        await offerEverything()
    }

    private func offerEverything() async {
        let books = cloudBooks.union(await store.booksInPlay())

        engine?.state.add(pendingDatabaseChanges: [ .saveZone(CKRecordZone(zoneID: CloudName.zone)) ])
        cloudBooks = []

        for workId in books { await join(workId) }
    }
}

extension CloudSync {
    /// Sends what is waiting while the system still lets the app run.
    @MainActor
    static func sendBeforeSuspending() {
        let task = UIApplication.shared.beginBackgroundTask(withName: "cloud.send")

        Task {
            // The reader writes its last position as the app leaves the screen, and that has to reach
            // the engine before it sends.
            try? await Task.sleep(for: .seconds(1))
            await shared.send()
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}
