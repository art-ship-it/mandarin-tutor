import Foundation

/// Builds one continuous, multi-line transcript out of many short recognition segments.
///
/// Apple's recogniser works in segments: a segment ends when the learner pauses, when the
/// service reaches its length limit, or when it hits an error. Keeping the finished
/// segments here means a restart never erases what was already said.
struct TranscriptAccumulator: Equatable {
    /// Finished text. Lines are separated by "\n".
    private(set) var committed = ""
    /// The segment being recognised right now. It may still change.
    private(set) var live = ""

    init(committed: String = "") {
        self.committed = committed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Everything the learner has said, as shown in the text box.
    var text: String { Self.join(committed, live, newLine: false) }

    var isEmpty: Bool { text.isEmpty }

    /// Replaces the partial result for the current segment.
    mutating func updateLive(_ partial: String) {
        live = partial.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finishes the current segment. `newLine` starts a new line for what is said next,
    /// as after a pause; otherwise the next words continue the same line.
    mutating func commitLive(newLine: Bool) {
        guard !live.isEmpty else { return }
        committed = Self.join(committed, live, newLine: false)
        live = ""
        if newLine { committed += "\n" }
    }

    /// Drops the unfinished segment, keeping finished text.
    mutating func discardLive() {
        live = ""
    }

    mutating func reset(to text: String = "") {
        committed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        live = ""
    }

    /// Joins two pieces. Chinese needs no space between pieces; other scripts get one.
    static func join(_ first: String, _ second: String, newLine: Bool) -> String {
        if first.isEmpty { return second }
        if second.isEmpty { return first }
        if first.hasSuffix("\n") || newLine {
            return first.trimmingCharacters(in: .newlines) + "\n" + second
        }
        guard let last = first.last, let next = second.first else { return first + second }
        if isCJK(last) || isCJK(next) || last.isWhitespace || next.isWhitespace {
            return first + second
        }
        return first + " " + second
    }

    static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x3000...0x303F, 0x20000...0x2FA1F:
                return true
            default:
                return false
            }
        }
    }
}

/// Words that help the recogniser choose between similar sounds.
enum SpeechContext {
    /// Chinese phrases (two to six characters) found in a tutor reply.
    static func chinesePhrases(in text: String, limit: Int = 40) -> [String] {
        var phrases: [String] = []
        var seen = Set<String>()
        var run = ""
        func flush() {
            let count = run.count
            if (2...6).contains(count), seen.insert(run).inserted {
                phrases.append(run)
            }
            run = ""
        }
        for character in text {
            if TranscriptAccumulator.isCJK(character), !"，。！？、；：（）「」《》“”‘’".contains(character) {
                run.append(character)
                if run.count > 6 { run.removeFirst() }
            } else {
                flush()
            }
        }
        flush()
        return Array(phrases.prefix(limit))
    }

    /// At most `limit` phrases: the tutor's latest words first, then the learner's vocabulary.
    static func contextualStrings(lastTutorReply: String?, vocabulary: [String], limit: Int = 100) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        let candidates = (lastTutorReply.map { chinesePhrases(in: $0) } ?? []) + vocabulary
        for phrase in candidates {
            let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 40, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
            if result.count >= limit { break }
        }
        return result
    }
}

/// Which segment endings are worth restarting after, and when to give up.
struct RecognitionRestartPolicy: Equatable {
    /// How many fast, empty segments in a row end listening.
    static let rapidFailureLimit = 3
    /// How many silent segments in a row end listening.
    static let silentSegmentLimit = 3
    /// A segment that ends sooner than this without any words counts as a failure.
    static let rapidSeconds: TimeInterval = 2.0

    private(set) var rapidFailures = 0
    private(set) var silentSegments = 0

    enum Decision: Equatable {
        case restart
        case stopQuietly
        case stopWithFailure
    }

    /// Records how a segment ended and says what to do next.
    mutating func segmentEnded(heardWords: Bool, duration: TimeInterval, failed: Bool) -> Decision {
        if heardWords {
            rapidFailures = 0
            silentSegments = 0
            return .restart
        }
        silentSegments += 1
        if failed && duration < Self.rapidSeconds {
            rapidFailures += 1
            if rapidFailures >= Self.rapidFailureLimit { return .stopWithFailure }
        } else if !failed {
            rapidFailures = 0
        }
        return silentSegments >= Self.silentSegmentLimit ? .stopQuietly : .restart
    }

    mutating func reset() {
        rapidFailures = 0
        silentSegments = 0
    }
}
