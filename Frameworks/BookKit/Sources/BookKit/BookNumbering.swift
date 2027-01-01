//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

/// How a book that came from a file is numbered.
///
/// The service counts works up from one, so these count down from below zero and the two can never
/// collide. Ask before calling a service about a book: a book from a file has its text on the device
/// and nowhere else, and there is nothing on the other end to answer.
public enum BookNumbering {
    /// Ids a single book's chapters are taken from. A book at `-1_000_000` numbers its chapters
    /// `-1_000_001` upwards, so the chapter table's primary key stays unique across the whole library.
    private static let block = 1_000_000

    /// Where the sequences worked out from a fingerprint start; below it are books a device counted itself.
    private static let firstShared = 1_000_000
    /// How many shared sequences there are, kept so the lowest chapter id stays inside a double's 53 bits.
    private static let sharedCount: UInt64 = 8_000_000_000

    public static func isLocal(_ workId: Int) -> Bool { workId < 0 }

    /// True where the id was worked out from the book's fingerprint, and so is the same on every device.
    public static func isShared(_ workId: Int) -> Bool { isLocal(workId) && sequence(workId: workId) >= firstShared }

    /// The work id for the nth book imported on this device, counting from one.
    public static func workId(sequence: Int) -> Int { -sequence * block }

    /// The work id every device gives the book with this fingerprint.
    ///
    /// - Parameter probe: how many ids are already taken by other books; nought for all but a collision.
    public static func workId(fingerprint: String, probe: Int = 0) -> Int {
        let hash = fingerprint.utf8.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }

        return workId(sequence: firstShared + Int((hash &+ UInt64(probe)) % sharedCount))
    }

    public static func sequence(workId: Int) -> Int { -workId / block }

    /// The id of a chapter at `index` within a local book, counting from zero.
    public static func chapterId(workId: Int, index: Int) -> Int { workId - index - 1 }
}
