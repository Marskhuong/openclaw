import Foundation

/// Dictation ended before the person stopped it: the words heard until then are kept, and the reason is shown.
public struct PoseidonDictationStopped: LocalizedError {
    public let words: String
    public let reason: String

    public init(words: String, reason: String) {
        self.words = words
        self.reason = reason
    }

    public var errorDescription: String? {
        self.reason
    }
}
