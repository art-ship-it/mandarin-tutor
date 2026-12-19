import Foundation

struct LessonVocabulary: Identifiable {
    let simplified: String
    let pinyin: String
    let meaning: String

    var id: String { simplified }
}

struct LessonQuestion: Identifiable {
    let prompt: String
    let choices: [String]
    let correctIndex: Int
    let explanation: String

    var id: String { prompt }
}

struct MandarinLesson: Identifiable {
    let id: String
    let title: String
    let level: String
    let introduction: String
    let vocabulary: [LessonVocabulary]
    let questions: [LessonQuestion]

    static let all: [MandarinLesson] = [
        MandarinLesson(
            id: "greetings",
            title: "First greetings",
            level: "FOUNDATIONS · 5 MIN",
            introduction: "Meet someone with a warm hello, a thank-you, and a natural goodbye.",
            vocabulary: [
                LessonVocabulary(simplified: "你好", pinyin: "nǐ hǎo", meaning: "hello"),
                LessonVocabulary(simplified: "谢谢", pinyin: "xièxie", meaning: "thank you"),
                LessonVocabulary(simplified: "再见", pinyin: "zàijiàn", meaning: "goodbye")
            ],
            questions: [
                LessonQuestion(
                    prompt: "What does “nǐ hǎo” mean?",
                    choices: ["Hello", "Thank you", "Goodbye"],
                    correctIndex: 0,
                    explanation: "你好 (nǐ hǎo) is the everyday greeting “hello”."
                ),
                LessonQuestion(
                    prompt: "Choose the phrase for “thank you”.",
                    choices: ["再见", "谢谢", "你好"],
                    correctIndex: 1,
                    explanation: "谢谢 (xièxie) means “thank you”."
                ),
                LessonQuestion(
                    prompt: "Which phrase means “goodbye”?",
                    choices: ["谢谢", "你好", "再见"],
                    correctIndex: 2,
                    explanation: "再见 (zàijiàn) literally suggests seeing someone again."
                )
            ]
        ),
        MandarinLesson(
            id: "introductions",
            title: "Say your name",
            level: "FOUNDATIONS · 6 MIN",
            introduction: "Introduce yourself and ask someone’s name with a simple exchange.",
            vocabulary: [
                LessonVocabulary(simplified: "我", pinyin: "wǒ", meaning: "I; me"),
                LessonVocabulary(simplified: "叫", pinyin: "jiào", meaning: "to be called"),
                LessonVocabulary(simplified: "你呢？", pinyin: "nǐ ne?", meaning: "and you?")
            ],
            questions: [
                LessonQuestion(
                    prompt: "What does “wǒ” mean?",
                    choices: ["you", "I; me", "name"],
                    correctIndex: 1,
                    explanation: "我 (wǒ) is the first-person pronoun “I” or “me”."
                ),
                LessonQuestion(
                    prompt: "Complete: 我 ___ Alex。 (I’m called Alex.)",
                    choices: ["叫", "好", "呢"],
                    correctIndex: 0,
                    explanation: "叫 (jiào) means “to be called” in this introduction."
                ),
                LessonQuestion(
                    prompt: "What is a natural meaning for “nǐ ne?”",
                    choices: ["Who are you?", "And you?", "Good morning"],
                    correctIndex: 1,
                    explanation: "呢 (ne) can turn the question back: “and you?”"
                )
            ]
        ),
        MandarinLesson(
            id: "ordering-tea",
            title: "Order a drink",
            level: "EVERYDAY CHINESE · 6 MIN",
            introduction: "Use a polite request to order tea at a café.",
            vocabulary: [
                LessonVocabulary(simplified: "请", pinyin: "qǐng", meaning: "please"),
                LessonVocabulary(simplified: "喝", pinyin: "hē", meaning: "to drink"),
                LessonVocabulary(simplified: "茶", pinyin: "chá", meaning: "tea")
            ],
            questions: [
                LessonQuestion(
                    prompt: "Which character means “tea”?",
                    choices: ["茶", "喝", "请"],
                    correctIndex: 0,
                    explanation: "茶 (chá) means “tea”."
                ),
                LessonQuestion(
                    prompt: "What does “hē” mean?",
                    choices: ["please", "to drink", "water"],
                    correctIndex: 1,
                    explanation: "喝 (hē) is the verb “to drink”."
                ),
                LessonQuestion(
                    prompt: "Which word makes a request polite?",
                    choices: ["请", "茶", "我"],
                    correctIndex: 0,
                    explanation: "请 (qǐng) means “please” and softens a request."
                )
            ]
        )
    ]
}
