import Foundation
import SwiftUI

/// What is sent to the tutor, as opposed to what stays on screen.
enum ChatHistory {
    static let sentTurnLimit = 12

    /// The latest turns, starting with something the learner said.
    static func prompt(from turns: [ChatTurn], limit: Int = sentTurnLimit) -> [ChatTurn] {
        var window = Array(turns.suffix(limit))
        while window.count > 1, window.first?.role == "assistant" {
            window.removeFirst()
        }
        return window
    }

    /// A reply is missing when the learner spoke last.
    static func awaitsReply(_ turns: [ChatTurn]) -> Bool {
        turns.last?.role == "user"
    }
}

/// A tutor reply split into what the learner reads and what the tutor asked
/// to remember about them.
struct TutorReply: Equatable {
    struct Memory: Equatable {
        let kind: TutorMemoryKind
        let content: String
    }

    let text: String
    let memories: [Memory]

    static let memoryInstruction = """
    When the learner states a lasting goal, interest, strength or difficulty that would help with future lessons, add one line at the very end of your reply in exactly this form: [[remember: goal: short fact]] (the kind is goal, interest, strength, weakness or note). Do this rarely. Never record passwords, contact details, addresses, health or other sensitive personal information.
    """

    static func parse(_ raw: String) -> TutorReply {
        var memories: [Memory] = []
        let whole = NSRange(raw.startIndex..., in: raw)
        if let tag = try? NSRegularExpression(
            pattern: #"\[\[\s*remember\s*[:：]\s*([A-Za-z]+)\s*[:：]\s*([^\]\n]+?)\s*\]\]"#,
            options: .caseInsensitive
        ) {
            for match in tag.matches(in: raw, range: whole).prefix(3) {
                guard let kindRange = Range(match.range(at: 1), in: raw),
                      let contentRange = Range(match.range(at: 2), in: raw) else { continue }
                let name = raw[kindRange].lowercased()
                let kind = name == "difficulty" ? TutorMemoryKind.weakness : TutorMemoryKind(rawValue: name) ?? .note
                let content = String(raw[contentRange])
                if isSafeToRemember(content) {
                    memories.append(Memory(kind: kind, content: content))
                }
            }
        }
        // Also removes a tag cut off by the output limit.
        var text = raw.replacingOccurrences(
            of: #"(?i)\[\[\s*remember[^\]\n]*(\]\])?"#,
            with: "",
            options: .regularExpression
        )
        text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            text = "好的。(Noted.)"
        }
        return TutorReply(text: text, memories: memories)
    }

    /// A last check so obvious contact details and secrets are not kept.
    static func isSafeToRemember(_ content: String) -> Bool {
        let patterns = [#"\d{6,}"#, #"\S+@\S+\.\S+"#, #"(?i)password|passcode|\bpin\b|api key|sk-or-"#]
        return !patterns.contains { content.range(of: $0, options: .regularExpression) != nil }
    }
}

/// Makes the light Markdown that chat models write readable.
enum TutorMarkdown {
    static func attributed(_ text: String) -> AttributedString {
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.drop(while: { $0 == " " })
            let indent = String(line.prefix(line.count - trimmed.count))
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop(while: { $0 == "#" || $0 == " " })
                if heading.isEmpty { return "" }
                return heading.contains("**") ? String(heading) : "**\(heading)**"
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                return indent + "• " + trimmed.dropFirst(2)
            }
            return line
        }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        guard var result = try? AttributedString(markdown: lines.joined(separator: "\n"), options: options) else {
            return AttributedString(text)
        }
        // Links written by a model are not made tappable.
        let linked = result.runs.filter { $0.link != nil }.map(\.range)
        for range in linked {
            result[range].link = nil
        }
        return result
    }
}

/// Files made for sharing are removed once the learner who made them leaves.
enum TemporaryExports {
    static let prefixes = ["MandarinTutor-", "mandarin-tutor-export-", "mandarin-dictation-"]

    static func removeAll(in directory: URL = FileManager.default.temporaryDirectory) {
        let manager = FileManager.default
        let names = (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where prefixes.contains(where: name.hasPrefix) {
            try? manager.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}
