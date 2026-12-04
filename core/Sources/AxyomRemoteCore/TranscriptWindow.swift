import Foundation

/// Which part of a session the phone downloads. A long session used to come down
/// whole every time it was opened, which made the phone slow; now it opens with
/// the newest rows and fetches older ones only when asked ("Show earlier").
public enum TranscriptWindow {
    /// Rows fetched when a session opens, and per "Show earlier" from the PC.
    public static let tail = 300

    public enum Plan: Equatable {
        /// Everything (short session, or nothing known about its size).
        case full
        /// Only rows after this sequence (the cached copy is recent enough).
        case after(Int)
        /// Only the newest rows: everything after this sequence.
        case tail(Int)
    }

    /// How to open a session, from the newest cached row and the session's message count.
    /// The server numbers rows 1, 2, 3... per session, so the count points at the newest rows.
    public static func plan(cachedMax: Int?, messageCount: Int?, tail: Int = tail) -> Plan {
        guard let count = messageCount, count > tail + 50 else {
            return cachedMax.map { .after($0) } ?? .full
        }
        if let cached = cachedMax, cached >= count - tail { return .after(cached) }
        return .tail(count - tail)
    }

    /// A tail this short means the count did not match the server's numbering: load everything instead.
    public static func tailLooksWrong(received: Int) -> Bool { received < 30 }

    /// Where the next page of older rows starts (exclusive), or nil when the first row is the session's first.
    public static func olderStart(firstSequence: Int, page: Int = tail) -> Int? {
        guard firstSequence > 1 else { return nil }
        return max(0, firstSequence - page - 1)
    }
}
