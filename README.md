# Mandarin Tutor

A native SwiftUI Mandarin tutor for the iPad. Several learners can share one iPad, each with a PIN-protected profile and completely separate vocabulary, homework, progress, conversations and tutor memory. Most of the app works offline. An optional AI tutor, which you connect with your own OpenRouter key, adds conversation, voice replies and AI-written homework.

> **Project status: in development, not released.** The code builds and its automated tests pass on GitHub-hosted runners. It has **not yet been installed or run on a physical iPad**, and the Sileo repository has **not been published**. See [Status and verification](#status-and-verification) for exactly what has and has not been checked.

## Screenshots

Screenshots are not available yet. They will be added once they can be captured from a real run of the app, not from mock-ups.

## Features

**Learner accounts**
- Multiple profiles, each protected by a 4–8 digit PIN (stored only as a salted PBKDF2 hash).
- Every learner has separate conversations, voice transcripts, vocabulary, homework, progress, handwriting history, reminders and AI settings. Switching or locking a profile clears its on-screen state and cancels its in-flight requests.
- A profile locks itself after five minutes in the background.
- Deleting a profile removes its data, its saved API key and its AI availability record.

**Learning (works offline)**
- Offline dictionary with about 122,900 entries and 10,985 characters, built from CC-CEDICT and word-frequency data. Search by characters, pinyin or English.
- Vocabulary with spaced repetition, search and filters, flashcards, recall and multiple-choice review.
- Homework from the whole dictionary or from words due for review, marked automatically with explanations, saved per learner, with optional deadlines and reminders.
- Dictation with spoken prompts.
- Guided lessons, reading passages and listening practice.
- Handwriting practice with Apple Pencil or touch: stroke-order guides and tracing for the 9,574 characters in the bundled stroke data, plus a comparison of your strokes against the guide. The app does **not** claim to recognise or grade handwriting beyond that comparison.
- Pronunciation practice using speech recognition, with tone guidance from the dictionary. It does **not** claim to measure Mandarin tones from a transcript.
- Progress dashboard, daily study goal and local study reminders with generic Lock Screen wording.
- A4 PDF worksheets with separate answer keys (vocabulary, homework, dictation, handwriting grids), plus JSON profile backup and restore.

**AI tutor (needs an OpenRouter key and credits or a free model)**
- Text and voice conversation, tutor memory notes, adaptive explanations and AI-written homework.
- Change the model at any time in AI settings; free models are labelled.
- The app is clear that the tutor is an AI that can make mistakes.

No AI model runs on the iPad itself. Without a key, or when credits run out, the tutor features are off and everything listed under "works offline" keeps working.

## When OpenRouter credits run out

The app handles this deliberately rather than failing repeatedly:

- It recognises OpenRouter's insufficient-credit (HTTP 402), bad-key (401, and 403 not caused by moderation), rate-limit (429), free-model daily-limit and model-unavailable errors, including errors delivered inside an HTTP 200 response.
- After insufficient credits, a rejected key, a rate limit or the free-model daily limit, the tutor is **paused for that learner**: no further requests are sent. The pause is remembered across app restarts. It lifts when you save a different key, choose a model the pause does not cover, tap **Check again**, or (for rate limits and the daily free limit) when the wait ends.
- Your typed message stays in the box, saved conversations stay readable and all progress is kept.
- The app **never switches model automatically**, so it can never move you to a paid model on its own. It tells you what happened and what you can do: add credits, lower "Maximum output", or pick a model whose ID ends in `:free`.
- **Settings → AI availability and usage** shows the current state, request counts for this profile, and (when OpenRouter reports them) credits used, any key spending limit remaining and today's free-model requests. Checking usage does not spend credits.

OpenRouter publishes the free-model limits and error meanings in its documentation ([limits](https://openrouter.ai/docs/api-reference/limits), [errors](https://openrouter.ai/docs/api-reference/errors)). They can change, so check them rather than relying on this README.

AI providers are behind a small protocol (`TutorAIProvider`, in `MandarinTutor/AIProvider.swift`) and a gateway that handles pausing and bookkeeping, so another provider can be added without changing the screens. Only OpenRouter is implemented.

## OpenRouter setup

1. Create an account and an API key at [openrouter.ai](https://openrouter.ai).
2. In the app, open a profile, then **AI settings** (key icon in the tutor chat, or the profile's settings).
3. Paste the key and tap **Save key securely**. It is stored in the iPad Keychain, separately for each profile, and is never written to a file, backup or export.
4. Pick a model (use **Show free models only** to see free ones) and tap **Test connection**. A test sends one tiny request and may cost a fraction of a credit on a paid model.

What is sent to OpenRouter: the conversation messages, the learner's level and learning summary, and saved tutor-memory notes. The profile name, PIN and other learners' data are never sent. The tutor chat screen says this before you start.

## Privacy

- All learner data is stored on the iPad in the app's local database. There is no Mandarin Tutor server, account system or analytics.
- Network use: OpenRouter requests when you use AI features, the OpenRouter model list and usage check in settings, and Apple's speech recognition (on-device where the iPad supports it, otherwise Apple's service, which the app tells you).
- Backups exclude PINs and API keys. They can still contain private conversations, so share them carefully.
- Updating or removing the Sileo package does not delete learner data (see [INSTALLATION.md](INSTALLATION.md)). Before the first launch of a new app version, the app also copies the database into a `Backups` folder next to it and keeps the three most recent copies.

## Architecture

| Area | Files |
| --- | --- |
| App entry, store failure screen | `MandarinTutorApp.swift` |
| Accounts, PINs, session isolation | `Account*.swift`, `PINHasher.swift`, `AccountSessionCoordinator.swift` |
| Local data (programmatic Core Data on SQLite) | `PersistenceController.swift`, `StoreSnapshots.swift`, `LearningRepository.swift` |
| AI provider layer | `AIProvider.swift`, `TutorServices.swift`, `AIStatusViews.swift`, `AISettingsView.swift` |
| Tutor chat and voice | `TutorConversationView.swift`, `VoicePracticeView.swift`, `SpeechText.swift`, `ConversationSupport.swift` |
| Dictionary, vocabulary, homework | `DictionaryStore.swift`, `DictionaryViews.swift`, `DictionaryPractice.swift`, `LearningViews.swift`, `HomeworkViews.swift` |
| Handwriting and stroke order | `CharacterWritingLabView.swift`, `StrokeComparison.swift`, `StrokeOrderGuide.swift` |
| Progress, reminders, PDFs | `StudyTracking.swift`, `StudyReminderScheduler.swift`, `VocabularyWorksheetPDF.swift` |
| Rootless Debian packaging and repository tools | `packaging/rootless/` |

Technology: Swift, SwiftUI, Core Data (SQLite), PencilKit, AVFoundation and Speech, Keychain, UserNotifications, UIKit PDF rendering. There are no third-party Swift dependencies. The iPad build is `arm64`, iPad-only, with an iPadOS 17.0 minimum deployment target.

## Supported hardware and iPadOS

- Designed and tested against the 10.5-inch iPad Pro (A10X) running iPadOS 17.7.11, in portrait and landscape.
- Requires iPadOS 17.0 or later. It is iPad-only.
- CI runs the tests on an iPad simulator running iOS 18.5, because that is what GitHub's hosted runner provides. That is not the same as running on iPadOS 17.7.11 or on the real iPad.

## Building and testing

You do not need a Mac or administrator access. GitHub Actions (`.github/workflows/ios.yml`) runs on a hosted macOS runner with Xcode 16.4 for every push:

1. XCTest unit tests on an iPad simulator (80 at the time of writing, covering account isolation, the dictionary and spaced repetition, AI failure handling, and data snapshots).
2. An unsigned `arm64` archive and unsigned IPA (uploaded as a workflow artifact; it cannot be installed as it is).
3. The rootless `.deb` is built from that archive and signed with the real `ldid` on the macOS runner. CI then reads the code signature out of the executable itself and requires the exact entitlements (XML and DER, page hashes sealed), and checks package layout, architecture, metadata, repository indexes and hashes, and that a later build sorts as an update. Apple's `codesign` does not accept `ldid`'s DER form; see [INSTALLATION.md](INSTALLATION.md).
4. A separate job drives the real app on an iPad simulator in portrait and landscape: it creates a learner, opens the eight study screens, checks PIN locking and wrong-PIN rejection, and exports screenshots as a workflow artifact. It is reported but does not fail the run yet, because it is new.
5. A separate Linux job runs the packaging tests with the real `dpkg`, installing, upgrading, removing and purging the package in a scratch root and checking that data outside the package is untouched.

Locally, with Xcode: open `MandarinTutor.xcodeproj` and run the `MandarinTutor` scheme. The packaging tests run anywhere with Python 3: `python3 -m unittest discover -s packaging/rootless/tests`.

## Installation

See [INSTALLATION.md](INSTALLATION.md). In short, the intended route is Sileo on a palera1n rootless jailbreak. The package, repository and update logic exist and are tested off-device, but **installation on the iPad has not been verified yet**, and the repository is deliberately **not published**. [PHYSICAL_DEVICE_TESTING.md](PHYSICAL_DEVICE_TESTING.md) is the checklist for the first real install.

## Status and verification

| Area | State |
| --- | --- |
| Unit tests and `arm64` build on GitHub Actions | Automated, run on every push |
| Packaging, repository and update logic | Tested off-device (including real `dpkg` upgrade, remove and purge) |
| Real `ldid` signing and entitlement read-back of the archived app | Verified on the macOS runner (not on the iPad) |
| UI tour in portrait and landscape on an iPad simulator | Automated; the simulator is not a 10.5-inch iPad on iPadOS 17.7.11 |
| Installing, launching and updating on the iPad through Sileo | **Not verified** |
| App behaviour on iPadOS 17.7.11 and the 10.5-inch screen | **Not verified** |
| Voice, Apple Pencil, Keychain, notifications on the iPad | **Not verified** |
| Screenshots | Not available yet |

## Known limitations

- On a palera1n jailbreak the app only runs while the device is jailbroken. After a full reboot you must run palera1n again before it will launch; your data is kept.
- Not yet run on real hardware; expect device-only issues to turn up.
- Sileo/palera1n installation depends on the exact entitlements and signing being accepted on the device. If they are not, the fix is a small, documented change, not a redesign; see [INSTALLATION.md](INSTALLATION.md).
- Handwriting is compared with the stroke guide only; it is not recognised or scored by a trained model. Tones are not measured from speech.
- Stroke guides cover the characters in the bundled dataset (9,574) and follow Mainland China stroke order.
- The dictionary is CC-CEDICT: community-maintained, with some entries missing or imperfect. Frequency order is not an HSK syllabus.
- AI answers can contain mistakes in characters, pinyin and grammar.
- The tutor needs an internet connection and an OpenRouter key; the iPad has no on-device AI.
- Only OpenRouter is supported as an AI provider.
- Backups are JSON files you move yourself; there is no cloud sync.

## Licence and third-party data

**This project currently has no licence file.** Under default copyright law that means all rights are reserved by the author: others may view the code on GitHub but may not copy, modify or redistribute it. Choosing a licence (for example MIT or Apache-2.0 to allow reuse, or keeping it unlicensed) is the owner's decision and has not been made here.

Bundled data carries its own licences, which apply regardless:

- Dictionary: [CC-CEDICT](https://cc-cedict.org/) and [wordfreq](https://github.com/rspeer/wordfreq), both CC BY-SA 4.0. The derived database is shared under the same licence (`MandarinTutor/Resources/Dictionary/DICTIONARY-NOTICE.txt`). The ShareAlike terms need to be considered before any release that includes the database.
- Stroke order: [Make Me a Hanzi](https://github.com/skishore/makemeahanzi) data derived from Arphic PL fonts, under the Arphic Public License (`MandarinTutor/Resources/StrokeOrder/`).
