//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import BookRenderer
import BookStorage
import SwiftUI

@main
struct BookholdApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self)
    private var appDelegate

    @State
    private var session = SessionStore()

    @State
    private var settings = ReaderSettings()

    @State
    private var inbox = BookInbox.shared

    @Environment(\.scenePhase)
    private var scenePhase

    @State
    private var litres = LitresStore()

    @State
    private var backup = LibraryBackup()

    @State
    private var shelf = ShelfSettings()

    @State
    private var origins = BookOrigins()

    @State
    private var held = HeldBooks()

    private static var hasKeptHouse = false

    /// Hands the typesetter the picture shelf before anything asks it to set a page.
    init() {
        Renderers.connect()
    }

    var body: some Scene {
        WindowGroup {
            RootScreen.Component()
                .environment(session)
                .environment(settings)
                .environment(inbox)
                .environment(litres)
                .environment(backup)
                .environment(shelf)
                .environment(origins)
                .environment(held)
                .environment(\.pagePictures, CoverPictures())
                // Where each book came from is read once, and again whenever the shelf changes: a
                // book only arrives from somewhere by coming through the inbox.
                .task(id: inbox.importedAt) { await origins.refresh() }
                // Housekeeping, in this order and behind whatever the reader is doing. A book whose
                // text the device already holds under another number goes first, with its file, since
                // two services handing over one book left two of everything behind and nothing should
                // be read again for a book about to be dropped. Then every book read by a build that
                // made less of its file than this one does is read again, from the file kept for it.
                .task(priority: .utility) {
                    // Once a launch: every window runs this, and two passes at once would trip over
                    // each other's files.
                    guard !Self.hasKeptHouse else { return }

                    Self.hasKeptHouse = true

                    if await BookInstaller.removeDuplicates() > 0 { inbox.libraryChanged() }

                    // Covers a file brought are kept at the size a screen can use. Ones taken in before
                    // that are shrunk here, once, since a print-sized cover is thirty times the bytes.
                    await Covers.shrinkWhatWasKept()

                    // Chapters an earlier build kept as JSON are packed, once, so every book opens on
                    // the quick reading and not only the ones opened since.
                    await SQLiteBookStore.shared.packKeptChapters()

                    // Every chapter held and not yet set is set now, so no book's first opening
                    // waits for it.
                    await BookProcessor.shared.catchUpWithTheLibrary()

                    // Left for the reader to ask for until a library's worth of it has been watched:
                    // a re-read that loses one reading position loses it for good.
                    _ = inbox
                }
                // Reading kept in step with the reader's other devices, where the build was signed for iCloud.
                .task {
                    guard let container = CloudSync.containerIdentifier else { return }

                    await CloudSync.shared.start(container: container) { [session] book in
                        await CloudArrivals.take(book, session: session)
                    }
                    UIApplication.shared.registerForRemoteNotifications()
                }
                // The book a fresh install opens with, offered once. A reader who deletes it keeps it
                // deleted.
                .task { await FirstBook.offer(through: inbox) }
                // A book handed over by another app. The library screen may not exist yet, so the
                // reading-in happens away from it and the shelf picks the book up afterwards.
                .onOpenURL { url in
                    Task { await inbox.accept(url) }
                }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.taskIdentifier)) {
            await BackgroundRefresh.runSweep(session: session)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
                case .background:
                    BackgroundRefresh.scheduleNext()
                    CloudSync.sendBeforeSuspending()
                // Tokens last a day, so coming back to the app is the moment to renew one.
                case .active:
                    Task { await session.refresh() }
                    Task { await CloudSync.shared.fetch() }
                default: break
            }
        }
    }
}
