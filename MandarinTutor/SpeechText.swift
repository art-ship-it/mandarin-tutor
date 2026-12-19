import Foundation

enum SpeechLanguage: Equatable {
    case mandarin
    case english
}

struct SpeechSegment: Equatable {
    let language: SpeechLanguage
    let text: String
}

/// Splits a tutor reply into pieces that can each be read by the right voice.
/// Pinyin is left out: a Mandarin voice has already read the characters, and an
/// English voice would mangle it.
enum SpeechSegmenter {
    static func segments(from reply: String, includeEnglish: Bool) -> [SpeechSegment] {
        var segments: [SpeechSegment] = []
        var current = ""
        var language: SpeechLanguage?

        func close() {
            defer {
                current = ""
                language = nil
            }
            guard let language else { return }
            var text = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if language == .english {
                guard includeEnglish else { return }
                text = removingPinyin(from: text)
                guard text.unicodeScalars.contains(where: isLatinLetter) else { return }
            }
            guard !text.isEmpty else { return }
            if let last = segments.last, last.language == language {
                let separator: String
                if language == .english {
                    separator = " "
                } else {
                    separator = last.text.last.map { "，。！？、".contains($0) } == true ? "" : "，"
                }
                segments[segments.count - 1] = SpeechSegment(language: language, text: last.text + separator + text)
            } else {
                segments.append(SpeechSegment(language: language, text: text))
            }
        }

        for scalar in reply.precomposedStringWithCanonicalMapping.unicodeScalars {
            if breaks.contains(Character(scalar)) {
                close()
            } else if isHan(scalar) {
                if language == .english {
                    // Digits just before Chinese text belong to it: "3个".
                    let trailing = String(current.reversed().prefix(while: { $0.isNumber }).reversed())
                    current.removeLast(trailing.count)
                    close()
                    current = trailing
                } else if language == nil {
                    current = String(current.filter(\.isNumber))
                }
                language = .mandarin
                current.unicodeScalars.append(scalar)
            } else if isLatinLetter(scalar) {
                if language == .mandarin { close() }
                language = .english
                current.unicodeScalars.append(scalar)
            } else if chinesePunctuation.contains(Character(scalar)) {
                if language == .mandarin {
                    current.unicodeScalars.append(scalar)
                }
            } else if !markup.contains(Character(scalar)) {
                current.unicodeScalars.append(scalar)
            }
        }
        close()
        return segments
    }

    static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (0x3400...0x4DBF).contains(value)
            || (0x4E00...0x9FFF).contains(value)
            || (0xF900...0xFAFF).contains(value)
            || (0x20000...0x2EBEF).contains(value)
    }

    private static let breaks: Set<Character> = [
        "\n", "(", ")", "（", "）", ":", "：", ";", "；", "\"", "“", "”", "—", "–", "/", "[", "]", "|", "「", "」"
    ]
    private static let chinesePunctuation: Set<Character> = ["，", "。", "！", "？", "、"]
    private static let markup: Set<Character> = ["*", "_", "#", "`", ">", "~"]
    private static let toneMarked = Set("āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜĀÁǍÀĒÉĚÈĪÍǏÌŌÓǑÒŪÚǓÙ")

    private static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x2E80 && scalar.properties.isAlphabetic
    }

    /// Drops a run that is mostly pinyin, or only the pinyin words in English.
    private static func removingPinyin(from text: String) -> String {
        let words = text.split(separator: " ")
        let marked = words.filter { word in word.contains(where: toneMarked.contains) }
        if marked.isEmpty { return text }
        if marked.count * 3 >= words.count { return "" }
        return words.filter { word in !word.contains(where: toneMarked.contains) }.joined(separator: " ")
    }
}

/// Compares what speech recognition wrote with what the learner meant to say.
/// This checks which characters were recognised. It says nothing about tones.
enum PronunciationCheck {
    struct Mark: Equatable {
        let character: String
        let recognised: Bool
    }

    static func compare(target: String, heard: String) -> [Mark] {
        let wanted = target.unicodeScalars.filter(SpeechSegmenter.isHan).map(String.init)
        let got = heard.unicodeScalars.filter(SpeechSegmenter.isHan).map(String.init)
        guard !wanted.isEmpty else { return [] }

        // Longest common subsequence, so one missed syllable does not spoil the rest.
        var length = Array(repeating: Array(repeating: 0, count: got.count + 1), count: wanted.count + 1)
        for i in stride(from: wanted.count - 1, through: 0, by: -1) {
            for j in stride(from: got.count - 1, through: 0, by: -1) {
                length[i][j] = wanted[i] == got[j]
                    ? length[i + 1][j + 1] + 1
                    : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var result: [Mark] = []
        var i = 0
        var j = 0
        while i < wanted.count {
            if j < got.count, wanted[i] == got[j] {
                result.append(Mark(character: wanted[i], recognised: true))
                i += 1
                j += 1
            } else if j < got.count, length[i][j + 1] >= length[i + 1][j] {
                j += 1
            } else {
                result.append(Mark(character: wanted[i], recognised: false))
                i += 1
            }
        }
        return result
    }
}

/// The tone a written pinyin syllable asks for, with advice on producing it.
struct ToneAdvice: Equatable {
    let syllable: String
    let tone: Int

    var name: String {
        switch tone {
        case 1: return "1st tone · high and level"
        case 2: return "2nd tone · rising"
        case 3: return "3rd tone · low, dipping"
        case 4: return "4th tone · sharp fall"
        default: return "neutral · light and short"
        }
    }

    var contour: String {
        switch tone {
        case 1: return "‾"
        case 2: return "╱"
        case 3: return "﹀"
        case 4: return "╲"
        default: return "·"
        }
    }

    static func syllables(in pinyin: String) -> [ToneAdvice] {
        let marks: [Set<Character>] = [
            Set("āēīōūǖĀĒĪŌŪ"),
            Set("áéíóúǘÁÉÍÓÚ"),
            Set("ǎěǐǒǔǚǍĚǏǑǓ"),
            Set("àèìòùǜÀÈÌÒÙ")
        ]
        return pinyin.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0 == " " || $0 == "'" || $0 == "’" || $0 == "-" })
            .map { part in
                let syllable = String(part)
                let tone = marks.firstIndex { set in syllable.contains(where: set.contains) }.map { $0 + 1 } ?? 5
                return ToneAdvice(syllable: syllable, tone: tone)
            }
    }

    /// The one sound change beginners most need to know about.
    static func sandhiNote(for syllables: [ToneAdvice]) -> String? {
        let pairs = zip(syllables, syllables.dropFirst())
        if pairs.contains(where: { $0.tone == 3 && $1.tone == 3 }) {
            return "Two 3rd tones in a row: say the first one as a rising 2nd tone."
        }
        if zip(syllables, syllables.dropFirst()).contains(where: { $0.syllable.lowercased() == "bù" && $1.tone == 4 }) {
            return "不 (bù) before a 4th tone is said as a rising 2nd tone: bú."
        }
        return nil
    }
}
