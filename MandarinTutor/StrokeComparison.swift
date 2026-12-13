import Foundation

/// Compares handwritten strokes with the reference centre lines of a character.
/// It looks at stroke count, order, direction and rough placement. It does not
/// judge calligraphy.
enum StrokeComparison {
    enum Verdict: Equatable {
        case correct
        case backwards
        case outOfOrder(expectedNumber: Int)
        case wrongShape
        case extra
    }

    struct Result: Equatable {
        /// One verdict for every stroke the learner drew, in the order drawn.
        let verdicts: [Verdict]
        let expectedCount: Int
        /// 0...1
        let score: Double

        var missingCount: Int { max(expectedCount - verdicts.count, 0) }

        var summary: String {
            let percent = Int((score * 100).rounded())
            if score >= 0.999 {
                return "All \(expectedCount) strokes are in the right order and direction."
            }
            return "\(percent)% match · \(verdicts.filter { $0 == .correct }.count) of \(expectedCount) strokes correct."
        }

        var advice: [String] {
            var lines = verdicts.enumerated().compactMap { index, verdict -> String? in
                let number = index + 1
                switch verdict {
                case .correct:
                    return nil
                case .backwards:
                    return "Stroke \(number) runs the wrong way. Start at the other end."
                case .outOfOrder(let expected):
                    return "Stroke \(number) you drew is stroke \(expected) of the character."
                case .wrongShape:
                    return "Stroke \(number) is in a different place or has a different shape."
                case .extra:
                    return "Stroke \(number) is extra."
                }
            }
            if missingCount > 0 {
                lines.append(missingCount == 1 ? "1 stroke is missing." : "\(missingCount) strokes are missing.")
            }
            return lines
        }
    }

    private static let sampleCount = 24

    /// `drawn` uses screen coordinates (y grows downwards). `medians` uses the
    /// Make Me a Hanzi coordinate system (y grows upwards, baseline at 900).
    static func compare(drawn: [[CGPoint]], medians: [[[Double]]]) -> Result {
        let reference = medians.map { stroke in
            stroke.compactMap { point in
                point.count >= 2 ? CGPoint(x: point[0], y: 900 - point[1]) : nil
            }
        }.filter { !$0.isEmpty }
        let written = drawn.filter { !$0.isEmpty }
        guard !reference.isEmpty, !written.isEmpty else {
            return Result(verdicts: [], expectedCount: reference.count, score: 0)
        }

        let expected = normalised(reference)
        let actual = normalised(written)
        var verdicts: [Verdict] = []
        var points = 0.0
        for (index, stroke) in actual.enumerated() {
            if index < expected.count, matches(stroke, expected[index]) {
                verdicts.append(.correct)
                points += 1
            } else if index < expected.count, matches(stroke.reversed(), expected[index]) {
                verdicts.append(.backwards)
                points += 0.5
            } else if let other = expected.indices.first(where: {
                $0 != index && matches(stroke, expected[$0])
            }) {
                verdicts.append(.outOfOrder(expectedNumber: other + 1))
                points += 0.5
            } else {
                verdicts.append(index < expected.count ? .wrongShape : .extra)
            }
        }
        let score = points / Double(max(expected.count, actual.count))
        return Result(verdicts: verdicts, expectedCount: expected.count, score: score)
    }

    /// Scales a whole character into a unit square, keeping its proportions, so
    /// that the size and position of the writing do not matter.
    private static func normalised(_ strokes: [[CGPoint]]) -> [[CGPoint]] {
        let all = strokes.flatMap { $0 }
        let minX = all.map(\.x).min() ?? 0
        let maxX = all.map(\.x).max() ?? 0
        let minY = all.map(\.y).min() ?? 0
        let maxY = all.map(\.y).max() ?? 0
        let size = max(maxX - minX, maxY - minY, 1)
        let offsetX = (1 - (maxX - minX) / size) / 2
        let offsetY = (1 - (maxY - minY) / size) / 2
        return strokes.map { stroke in
            resampled(stroke.map {
                CGPoint(x: ($0.x - minX) / size + offsetX, y: ($0.y - minY) / size + offsetY)
            })
        }
    }

    private static func resampled(_ points: [CGPoint]) -> [CGPoint] {
        let total = length(points)
        guard points.count > 1, total > 0 else {
            return Array(repeating: points.first ?? .zero, count: sampleCount)
        }
        let step = total / CGFloat(sampleCount - 1)
        var result = [points[0]]
        var travelled: CGFloat = 0
        var index = 1
        var previous = points[0]
        while index < points.count && result.count < sampleCount - 1 {
            let segment = distance(previous, points[index])
            let needed = step * CGFloat(result.count) - travelled
            if segment >= needed && segment > 0 {
                let fraction = needed / segment
                let next = CGPoint(
                    x: previous.x + (points[index].x - previous.x) * fraction,
                    y: previous.y + (points[index].y - previous.y) * fraction
                )
                travelled += needed
                previous = next
                result.append(next)
            } else {
                travelled += segment
                previous = points[index]
                index += 1
            }
        }
        while result.count < sampleCount {
            result.append(points[points.count - 1])
        }
        return result
    }

    private static func matches(_ stroke: [CGPoint], _ reference: [CGPoint]) -> Bool {
        guard stroke.count == reference.count, let start = stroke.first, let end = stroke.last,
              let referenceStart = reference.first, let referenceEnd = reference.last else {
            return false
        }
        let average = zip(stroke, reference).map { distance($0, $1) }.reduce(0, +)
            / CGFloat(stroke.count)
        guard average <= 0.17,
              distance(start, referenceStart) <= 0.28,
              distance(end, referenceEnd) <= 0.28 else {
            return false
        }
        let writtenLength = length(stroke)
        let expectedLength = length(reference)
        // Dots are short and naturally vary in length and angle.
        if expectedLength < 0.18 {
            return writtenLength < 0.45 && cosine(start, end, referenceStart, referenceEnd) > 0
        }
        let ratio = writtenLength / expectedLength
        return ratio > 0.5 && ratio < 1.9
            && cosine(start, end, referenceStart, referenceEnd) > 0.6
    }

    private static func cosine(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGFloat {
        let first = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let second = CGPoint(x: d.x - c.x, y: d.y - c.y)
        let magnitude = hypot(first.x, first.y) * hypot(second.x, second.y)
        guard magnitude > 0 else { return 0 }
        return (first.x * second.x + first.y * second.y) / magnitude
    }

    private static func length(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).map { distance($0, $1) }.reduce(0, +)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

/// The subset of SVG path commands used by the stroke outlines.
enum StrokePathCommand: Equatable {
    case move(CGPoint)
    case line(CGPoint)
    case quad(control: CGPoint, end: CGPoint)
    case curve(control1: CGPoint, control2: CGPoint, end: CGPoint)
    case close

    /// Converts an outline into commands in a unit square with y downwards.
    static func parse(_ path: String) -> [StrokePathCommand] {
        var tokens: [String] = []
        var number = ""
        func flush() {
            if !number.isEmpty {
                tokens.append(number)
                number = ""
            }
        }
        for character in path {
            if "MLQCZ".contains(character) {
                flush()
                tokens.append(String(character))
            } else if character == " " || character == "," {
                flush()
            } else {
                if character == "-" { flush() }
                number.append(character)
            }
        }
        flush()

        var index = 0
        var command = ""
        var result: [StrokePathCommand] = []
        func point() -> CGPoint? {
            guard index + 1 < tokens.count,
                  let x = Double(tokens[index]),
                  let y = Double(tokens[index + 1]) else { return nil }
            index += 2
            return CGPoint(x: x / 1024, y: (900 - y) / 1024)
        }
        while index < tokens.count {
            if tokens[index].count == 1, "MLQCZ".contains(tokens[index]) {
                command = tokens[index]
                index += 1
                if command == "Z" { result.append(.close) }
                continue
            }
            switch command {
            case "M":
                guard let end = point() else { return result }
                result.append(.move(end))
                command = "L"
            case "L":
                guard let end = point() else { return result }
                result.append(.line(end))
            case "Q":
                guard let control = point(), let end = point() else { return result }
                result.append(.quad(control: control, end: end))
            case "C":
                guard let first = point(), let second = point(), let end = point() else { return result }
                result.append(.curve(control1: first, control2: second, end: end))
            default:
                return result
            }
        }
        return result
    }
}
