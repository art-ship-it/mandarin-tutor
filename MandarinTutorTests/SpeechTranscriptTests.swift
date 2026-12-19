import XCTest
@testable import MandarinTutor

final class SpeechTranscriptTests: XCTestCase {
    func testPausesBecomeLinesAndNothingIsLost() {
        var transcript = TranscriptAccumulator()
        transcript.updateLive("你好")
        transcript.updateLive("你好我是亚瑟")
        transcript.commitLive(newLine: true)
        transcript.updateLive("我想学中文")

        XCTAssertEqual(transcript.text, "你好我是亚瑟\n我想学中文")
        transcript.commitLive(newLine: false)
        XCTAssertEqual(transcript.committed, "你好我是亚瑟\n我想学中文")
    }

    func testRestartsMidSentenceJoinWithoutBreakingTheLine() {
        var transcript = TranscriptAccumulator()
        transcript.updateLive("today I went to")
        transcript.commitLive(newLine: false)
        transcript.updateLive("the market")

        XCTAssertEqual(transcript.text, "today I went to the market")
    }

    func testChineseJoinsWithoutSpacesAndMixedTextKeepsThem() {
        XCTAssertEqual(TranscriptAccumulator.join("我喜欢", "喝茶", newLine: false), "我喜欢喝茶")
        XCTAssertEqual(TranscriptAccumulator.join("I like", "喝茶", newLine: false), "I like喝茶")
        XCTAssertEqual(TranscriptAccumulator.join("hello", "world", newLine: false), "hello world")
        XCTAssertEqual(TranscriptAccumulator.join("", "你好", newLine: true), "你好")
    }

    func testExistingTextIsKeptWhenListeningContinues() {
        var transcript = TranscriptAccumulator(committed: "  第一句  ")
        transcript.updateLive("第二句")

        XCTAssertEqual(transcript.text, "第一句第二句")
        transcript.discardLive()
        XCTAssertEqual(transcript.text, "第一句")
        transcript.reset()
        XCTAssertTrue(transcript.isEmpty)
    }

    func testEmptyLiveTextNeverAddsBlankLines() {
        var transcript = TranscriptAccumulator()
        transcript.commitLive(newLine: true)
        XCTAssertTrue(transcript.isEmpty)
        transcript.updateLive("你好")
        transcript.commitLive(newLine: true)
        transcript.commitLive(newLine: true)
        XCTAssertEqual(transcript.text.trimmingCharacters(in: .newlines), "你好")
    }

    func testContextualStringsPutTheTutorsWordsFirstWithoutDuplicates() {
        let phrases = SpeechContext.chinesePhrases(in: "你喜欢喝茶吗？我喜欢喝咖啡，谢谢！ Good job")
        XCTAssertTrue(phrases.contains("你喜欢喝茶吗"))
        XCTAssertTrue(phrases.contains("我喜欢喝咖啡"))
        XCTAssertTrue(phrases.contains("谢谢"))

        let hints = SpeechContext.contextualStrings(
            lastTutorReply: "你好，谢谢",
            vocabulary: ["谢谢", "朋友", "", "朋友"],
            limit: 10
        )
        XCTAssertEqual(hints, ["你好", "谢谢", "朋友"])
        XCTAssertEqual(SpeechContext.contextualStrings(lastTutorReply: nil, vocabulary: ["a", "b", "c"], limit: 2), ["a", "b"])
    }

    func testRestartPolicyKeepsGoingThroughSpeechAndGivesUpOnRepeatedFailure() {
        var policy = RecognitionRestartPolicy()
        XCTAssertEqual(policy.segmentEnded(heardWords: true, duration: 5, failed: false), .restart)
        XCTAssertEqual(policy.segmentEnded(heardWords: false, duration: 0.3, failed: true), .restart)
        XCTAssertEqual(policy.segmentEnded(heardWords: false, duration: 0.3, failed: true), .restart)
        XCTAssertEqual(policy.segmentEnded(heardWords: false, duration: 0.3, failed: true), .stopWithFailure)

        var quiet = RecognitionRestartPolicy()
        XCTAssertEqual(quiet.segmentEnded(heardWords: false, duration: 8, failed: false), .restart)
        XCTAssertEqual(quiet.segmentEnded(heardWords: false, duration: 8, failed: false), .restart)
        XCTAssertEqual(quiet.segmentEnded(heardWords: false, duration: 8, failed: false), .stopQuietly)

        var recovering = RecognitionRestartPolicy()
        XCTAssertEqual(recovering.segmentEnded(heardWords: false, duration: 0.3, failed: true), .restart)
        XCTAssertEqual(recovering.segmentEnded(heardWords: true, duration: 4, failed: false), .restart)
        XCTAssertEqual(recovering.segmentEnded(heardWords: false, duration: 0.3, failed: true), .restart)
    }

    func testLongConversationsKeepMoreTurnsForVoicePractice() {
        var turns: [ChatTurn] = []
        for index in 0..<15 {
            turns.append(ChatTurn(role: "user", content: "问题\(index)"))
            turns.append(ChatTurn(role: "assistant", content: "回答\(index)"))
        }
        turns.append(ChatTurn(role: "user", content: "最后一句"))

        let prompt = VoicePracticeView.voicePrompt(from: turns)
        XCTAssertGreaterThan(prompt.count, ChatHistory.sentTurnLimit)
        XCTAssertEqual(prompt.first?.role, "user")
        XCTAssertTrue(prompt.last?.content.hasSuffix("最后一句") == true)
    }
}
