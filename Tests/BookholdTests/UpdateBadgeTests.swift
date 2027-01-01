//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import Foundation
import Testing

@testable import Bookhold

/// A quiet book keeps its new chapters but shows none of them.
@Suite(.serialized)
struct UpdateBadgeTests {
    private static let loud = -990_001
    private static let quiet = -990_002

    @Test
    func aQuietBookIsLeftOutUntilItSpeaksAgain() async {
        let kept = UserDefaults.standard.dictionary(forKey: "updates.newChaptersByWork")
        let keptQuiet = UserDefaults.standard.array(forKey: "updates.quietWorks")
        defer {
            UserDefaults.standard.set(kept, forKey: "updates.newChaptersByWork")
            UserDefaults.standard.set(keptQuiet, forKey: "updates.quietWorks")
        }

        await UpdateBadge.clearAll()
        await UpdateBadge.record(
            ChapterUpdateService.Result(newChaptersByWork: [ Self.loud: 2, Self.quiet: 3 ], titlesByWork: [:]),
            isComplete: false
        )
        await UpdateBadge.setQuiet(true, workId: Self.quiet)

        #expect(UpdateBadge.newChaptersByWork == [ Self.loud: 2 ])
        #expect(UpdateBadge.newChapters(for: Self.quiet) == 0)

        await UpdateBadge.setQuiet(false, workId: Self.quiet)

        #expect(UpdateBadge.newChapters(for: Self.quiet) == 3)
    }
}
