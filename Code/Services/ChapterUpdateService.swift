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
import UserNotifications

/// Finds chapters published since the last sweep of the books the reader has open.
///
/// It doubles as the offline warmer: while it is walking them it stores every book and its contents,
/// downloads the chapters it just discovered, and then backfills whatever else is still missing, so a
/// book being read becomes readable without a network.
struct ChapterUpdateService: Sendable {
    /// What one sweep turned up.
    struct Result: Sendable {
        var newChaptersByWork: [Int: Int]
        var titlesByWork: [Int: String]

        var total: Int { newChaptersByWork.values.reduce(0, +) }
    }

    /// How many chapter bodies to download per sweep, so a long absence cannot run away with data.
    /// Newly published chapters come first; the rest of the budget backfills what is still missing.
    static let foregroundChapterBudget = 60
    /// A background window is short and killed when it overruns, so it takes a smaller bite.
    static let backgroundChapterBudget = 15

    private let client: AuthorTodayClient
    private let store: SQLiteBookStore

    init(client: AuthorTodayClient, store: SQLiteBookStore = .shared) {
        self.client = client
        self.store = store
    }

    /// Walks the books being read and reports what is new. Throws only when the library cannot be read.
    @discardableResult
    func check(chapterBudget: Int = ChapterUpdateService.foregroundChapterBudget) async throws -> Result {
        var library = try await client.fullUserLibrary()

        if await SeriesWatch(client: client, store: store).saveNewBooks(of: library.worksInLibrary) > 0 {
            library = try await client.fullUserLibrary()
        }

        let works = library.worksInLibrary.map(Book.init)

        await store.replaceLibrary(with: works)
        return await sweep(works: works, chapterBudget: chapterBudget)
    }

    /// The same walk over a library the caller has already fetched and stored, so a screen that has just
    /// reloaded its list does not ask for it twice.
    ///
    /// `isComplete` says `works` is the whole library rather than the few books a caller singled out,
    /// which is what ``UpdateBadge/lastCheckedAt`` dates.
    @discardableResult
    func sweep(
        works: [Book],
        chapterBudget: Int = ChapterUpdateService.foregroundChapterBudget,
        isComplete: Bool = true
    ) async -> Result {
        // Started, and with something still to come: a book nobody has opened has no chapters to
        // miss, and one written and read to its end has none left. Judged by the stored copy: the
        // service knows nothing of reading done here, and a book finished in this very refresh is still
        // asked for the chapters its author posted with it.
        let held = Dictionary(await store.books().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let opened = works.filter { work in
            let book = held[work.id] ?? work

            return book.isOpened && (!book.isDone() || book.isBoughtSinceItsContents)
        }
        // A background run is cut short without warning, so the books updated since their contents were
        // last asked for go first.
        let unchecked = Set(await unchecked(opened).map(\.id))
        let reading = opened.filter { unchecked.contains($0.id) } + opened.filter { !unchecked.contains($0.id) }
        var counts: [Int: Int] = [:]
        var titles: [Int: String] = [:]
        var budget = chapterBudget

        for work in reading {
            guard let contents = try? await client.workContents(id: work.id).map(BookChapter.init) else { continue }

            let fresh = await store.takeIn(chapters: contents, workId: work.id)

            if !fresh.isEmpty {
                counts[work.id] = fresh.count
                titles[work.id] = work.title
            }

            guard budget > 0 else { continue }

            let readable = contents.filter(\.isReadable).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
            let stored = await store.storedBodyIds(workId: work.id)
            let missing = fresh + readable.map(\.id).filter { !fresh.contains($0) && !stored.contains($0) }

            budget -= await download(chapters: missing.prefix(budget), workId: work.id)
        }

        let started = Set(reading.map(\.id))

        await fetchOpenings(
            of: works.filter { !started.contains($0.id) && !(held[$0.id] ?? $0).isFinishedReading },
            budget: budget
        )
        await BookProcessor.shared.catchUpWithTheLibrary()

        let result = Result(newChaptersByWork: counts, titlesByWork: titles)
        await UpdateBadge.record(result, isComplete: isComplete)
        await UpdateNotices.post(result)
        return result
    }

    /// The books the service has updated since their contents were last asked for, that have never had
    /// them asked for at all, or that were bought since: a purchase opens chapters and moves no date.
    func unchecked(_ works: [Book]) async -> [Book] {
        let checked = await store.contentsCheckedAt()
        let bought = Set(await store.books().filter(\.isBoughtSinceItsContents).map(\.id))

        return works.filter { work in
            if bought.contains(work.id) { return true }

            guard let updated = work.lastUpdateTime else { return false }

            return checked[work.id].map { updated > $0 } ?? true
        }
    }

    /// Fetches the chapter each of these books would open on, so a first opening asks the service nothing.
    ///
    /// A book already holding it costs no request, and each request made comes out of the budget.
    private func fetchOpenings(of works: [Book], budget: Int) async {
        var budget = budget

        for work in works where budget > 0 {
            var contents = await store.chapters(workId: work.id)

            if contents.isEmpty {
                budget -= 1

                guard let fetched = try? await client.workContents(id: work.id).map(BookChapter.init) else { continue }

                await store.store(chapters: fetched, workId: work.id)
                contents = fetched
            }

            guard let opening = await Self.opening(of: work.id, among: contents, in: store) else { continue }

            budget -= await download(chapters: [ opening ], workId: work.id)
        }
    }

    /// The chapter a book opens on: the one its reader stopped in, or its first.
    static func opening(of workId: Int, among contents: [BookChapter], in store: SQLiteBookStore) async -> Int? {
        let readable = contents.filter(\.isReadable).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
        let stopped = await store.position(workId: workId)?.chapterId

        return readable.first { $0.id == stopped }?.id ?? readable.first?.id
    }

    /// Downloads chapter bodies, reporting how many actually landed.
    private func download(chapters: some Sequence<Int>, workId: Int) async -> Int {
        var downloaded = 0

        for chapterId in chapters {
            guard await !store.hasBody(workId: workId, chapterId: chapterId) else { continue }
            guard let chapter = try? await client.chapterText(workId: workId, chapterId: chapterId) else { continue }

            await store.store(body: ChapterBody(chapter), workId: workId)
            downloaded += 1
        }

        return downloaded
    }
}

/// The new chapters each book has gained since the reader last opened it, and the app-icon badge: how
/// many books have some. A book the reader has quietened shows neither.
///
/// Kept in user defaults rather than the cache so the UI can read it synchronously while drawing.
enum UpdateBadge {
    private static let countsKey = "updates.newChaptersByWork"
    private static let checkedKey = "updates.lastCheckedAt"
    private static let quietKey = "updates.quietWorks"

    /// New chapters by book, leaving out the books the reader has quietened.
    static var newChaptersByWork: [Int: Int] {
        let quiet = quietWorks
        return storedCounts.filter { !quiet.contains($0.key) }
    }

    /// Every count, quietened books' too, so letting a book speak again brings its chapters back.
    private static var storedCounts: [Int: Int] {
        let raw = UserDefaults.standard.dictionary(forKey: countsKey) as? [String: Int] ?? [:]
        return Dictionary(
            raw.compactMap { key, value in Int(key).map { ($0, value) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The books whose new chapters neither mark them nor count towards the badge.
    static var quietWorks: Set<Int> {
        Set((UserDefaults.standard.array(forKey: quietKey) as? [Int]) ?? [])
    }

    static func isQuiet(_ workId: Int) -> Bool { quietWorks.contains(workId) }

    static func setQuiet(_ isQuiet: Bool, workId: Int) async {
        var quiet = quietWorks
        if isQuiet { quiet.insert(workId) } else { quiet.remove(workId) }
        UserDefaults.standard.set(quiet.sorted(), forKey: quietKey)

        if isQuiet { UpdateNotices.withdrawChapters(of: workId) }
        await applyBadge()
    }

    static var lastCheckedAt: Date? {
        UserDefaults.standard.object(forKey: checkedKey) as? Date
    }

    static func newChapters(for workId: Int) -> Int { newChaptersByWork[workId] ?? 0 }

    /// Only a sweep of the whole library dates ``lastCheckedAt``: a pass over the handful of books a
    /// screen singled out says nothing about the rest.
    static func record(_ result: ChapterUpdateService.Result, isComplete: Bool = true) async {
        let merged = storedCounts.merging(result.newChaptersByWork, uniquingKeysWith: +)
        write(merged)

        if isComplete { UserDefaults.standard.set(Date.now, forKey: checkedKey) }

        await applyBadge()
    }

    /// Called once the reader opens a book, so its chapters stop counting as unseen.
    static func clear(workId: Int) async {
        var counts = storedCounts
        counts.removeValue(forKey: workId)
        write(counts)
        UpdateNotices.withdrawChapters(of: workId)
        await applyBadge()
    }

    static func clearAll() async {
        write([:])
        await applyBadge()
    }

    private static func write(_ counts: [Int: Int]) {
        let raw = Dictionary(
            counts.filter { $0.value > 0 }.map { (String($0.key), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        UserDefaults.standard.set(raw, forKey: countsKey)
    }

    /// Recomputes the badge after something changed it without a sweep, such as the reader finishing
    /// a book or the library reloading.
    static func refresh() async { await applyBadge() }

    /// The badge counts books rather than chapters.
    private static func applyBadge() async {
        try? await UNUserNotificationCenter.current().setBadgeCount(newChaptersByWork.count)
    }

    /// Asks once for the badge and the alerts ``UpdateNotices`` posts.
    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [ .badge, .alert ])
    }
}
