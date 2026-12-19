# Mandarin Tutor

A native SwiftUI Mandarin tutor for the iPad. Several learners can share one iPad, each with a profile (optionally PIN-protected) and completely separate vocabulary, homework, progress, conversations and tutor memory. Most of the app works offline, including a course that never repeats a word or character for 13 years. An optional AI tutor, which you connect with your own OpenRouter key, adds conversation, voice replies and AI-written homework. An optional free cloud account (Supabase) syncs a learner between devices and powers administration.

**Idea and concept: Arthur.** © 2026 Arthur (art-ship-it). Source code under the [MIT Licence](LICENSE); bundled data keeps its own licences ([NOTICE.md](NOTICE.md)).

> **Project status: in development, not released.** The code builds and its automated tests pass on GitHub-hosted runners. It has **not yet been installed or run on a physical iPad**, and the Sileo repository has **not been published**. See [Status and verification](#status-and-verification) for exactly what has and has not been checked.

## Screenshots

Screenshots are not available yet. They will be added once they can be captured from a real run of the app, not from mock-ups.

## Features

**Learner accounts**
- Multiple profiles. When you create one you choose whether it has a PIN. A PIN is 4–8 digits entered on a built-in keypad and stored only as a salted PBKDF2 hash. A profile without a PIN opens with one tap; you can add or remove the PIN later in the profile's settings.
- Every learner has separate conversations, voice transcripts, vocabulary, homework, progress, handwriting history, reminders and AI settings. Switching or locking a profile clears its on-screen state and cancels its in-flight requests.
- A profile locks itself after five minutes in the background.
- Deleting a profile asks first, then removes its data, its saved API key, its AI availability record, its course progress and its milestones. If cloud sync had been enabled for it, the cloud copy is deleted too (queued until the iPad is online).
- Accounts are never expired automatically.

**Learning (works offline)**
- **Course:** pick a level (starter to advanced, or everything) and a pace (default 10 words and 2 characters a day). Each day brings new material from the whole dictionary, never one already introduced, with a short quiz. At the default pace the characters alone last about 13 years, and words last longer; a test checks the bundled dictionary has the capacity. Progress is a few kilobytes.
- **Milestones:** 73 achievements for words learned and mastered, streaks, study days and hours, correct answers, writing practice, homework, conversations and course length.
- **Study time counts real learning only:** answering, speaking, writing and chatting. Having a screen open does not count towards the daily goal.
- Offline dictionary with about 122,900 entries and 10,985 characters, built from CC-CEDICT and word-frequency data. Search by characters, pinyin or English.
- Vocabulary with spaced repetition, search and filters, flashcards, recall and multiple-choice review.
- **Writing sheets:** a customisable, printable A4 handwriting sheet. Choose the characters (due words, recent vocabulary or typed), the grid (田 or 米 or plain), box size, how many faint characters to trace and how many empty boxes to fill, then preview it and **Print** (iPadOS print sheet) or share the PDF. Choices are remembered per learner.
- Homework from the whole dictionary or from words due for review, marked automatically with explanations, saved per learner, with optional deadlines and reminders.
- Dictation with spoken prompts.
- Guided lessons, reading passages and listening practice.
- Handwriting practice with Apple Pencil or touch: stroke-order guides and tracing for the 9,574 characters in the bundled stroke data, plus a comparison of your strokes against the guide. The app does **not** claim to recognise or grade handwriting beyond that comparison.
- Pronunciation practice using speech recognition, with tone guidance from the dictionary. It does **not** claim to measure Mandarin tones from a transcript.
- **Voice practice:** tap **Speak now** and talk. Recognition continues through pauses, starts a new line after each pause and never discards earlier sentences; tap **Stop**, edit the text if needed and send it. **Hands-free conversation** sends each line after a pause, reads the tutor's reply aloud, then listens again. Recognition is given hints from the tutor's last reply and the learner's due vocabulary.
- Progress dashboard, daily study goal and local study reminders with generic Lock Screen wording.
- A4 PDF worksheets with separate answer keys (vocabulary, homework, dictation, handwriting grids), plus JSON profile backup and restore.

**Cloud account, sync and administration (optional)**
- A free Supabase backend (see [Cloud backend](#cloud-backend)) provides email-and-password sign-in, per-learner opt-in sync between devices, and an administrator panel. Local storage always works offline; the cloud is never required.
- **Administrator:** in **Settings → Cloud, administration and about** a signed-in user can enter the administrator code. The code is checked on the server and is not in this repository. Administrators can see platform and per-learner statistics (not learner content), delete learners and accounts, and set the worldwide AI address, the latest app version, an update note and an announcement.
- **Updates:** when the administrator publishes a newer version, the app shows a notice with an **Open in Sileo** link. Installing still happens in Sileo.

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

- Learner data is stored on the iPad in the app's local database. Nothing leaves the iPad unless you use the AI tutor, speech recognition online, or turn on cloud sync for that learner. There is no analytics.
- Cloud sync is off by default and is chosen per learner. When on, that learner's vocabulary, study days, attempts, homework, practice, conversations, tutor memory, course progress and milestones are stored in the Supabase database under your cloud account, protected by row-level security so one account cannot read another's rows. Learner PINs and OpenRouter keys are **never** synced. Administrators receive statistics only.
- The Supabase address and **publishable** key are in the app's source (`CloudService.swift`). That is by design for a client app: the key only allows what the database's row-level security rules allow. It is not a secret and gives no administrator access.
- The administrator-set AI address receives learners' OpenRouter keys and messages, so only an administrator you trust should set it; the app accepts only `https` addresses.
- Network use: OpenRouter requests when you use AI features, the OpenRouter model list and usage check in settings, Supabase when you sign in or sync, and Apple's speech recognition. Speech: when the iPad is online the recording is sent to Apple for much more accurate recognition; **Keep speech on this iPad** (Voice practice) keeps it on the device, which also works offline but makes more mistakes.
- Backups exclude PINs and API keys. They can still contain private conversations, so share them carefully.
- Updating or removing the Sileo package does not delete learner data (see [INSTALLATION.md](INSTALLATION.md)). Before the first launch of a new app version, the app also copies the database into a `Backups` folder next to it and keeps the three most recent copies.

## Architecture

| Area | Files |
| --- | --- |
| App entry, store failure screen | `MandarinTutorApp.swift` |
| Accounts, PINs, session isolation | `Account*.swift`, `PINHasher.swift`, `AccountSessionCoordinator.swift` |
| Local data (programmatic Core Data on SQLite) | `PersistenceController.swift`, `StoreSnapshots.swift`, `LearningRepository.swift` |
| AI provider layer | `AIProvider.swift`, `TutorServices.swift`, `AIStatusViews.swift`, `AISettingsView.swift` |
| Tutor chat and voice | `TutorConversationView.swift`, `VoicePracticeView.swift`, `SpeechTranscript.swift`, `SpeechText.swift`, `ConversationSupport.swift` |
| Course and milestones | `OfflineCourse.swift`, `CourseViews.swift`, `Milestones.swift`, `StudyActivity.swift`, `LearnerLocalStore.swift` |
| Cloud, sync and administration | `CloudService.swift`, `CloudSync.swift`, `CloudViews.swift`, `PlatformSettings.swift`, `supabase/` |
| Dictionary, vocabulary, homework | `DictionaryStore.swift`, `DictionaryViews.swift`, `DictionaryPractice.swift`, `LearningViews.swift`, `HomeworkViews.swift` |
| Handwriting and stroke order | `CharacterWritingLabView.swift`, `StrokeComparison.swift`, `StrokeOrderGuide.swift` |
| Progress, reminders, PDFs | `StudyTracking.swift`, `StudyReminderScheduler.swift`, `VocabularyWorksheetPDF.swift` |
| Rootless Debian packaging and repository tools | `packaging/rootless/` |

Technology: Swift, SwiftUI, Core Data (SQLite), PencilKit, AVFoundation and Speech, Keychain, UserNotifications, UIKit PDF rendering. There are no third-party Swift dependencies. The iPad build is `arm64`, iPad-only, with an iPadOS 17.0 minimum deployment target.

## Cloud backend

The cloud part is a free Supabase project (`mandarin-tutor`, region eu-west-2). Its schema is in `supabase/migrations/` and its row-level-security test is `supabase/tests/rls_test.sql`; the tests were run against the live project in a rolled-back transaction. Things to know:

- **Sign-up email.** Supabase's built-in email sender is heavily rate-limited and only emails project team members. For public sign-up, either turn off **Confirm email** (Supabase dashboard → Authentication → Providers → Email) or configure a custom SMTP sender. The app handles both outcomes. This setting cannot be changed from the app or from the tooling used to build it.
- **Free-plan limits.** Supabase pauses inactive free projects after about a week and does not provide managed backups on the free plan. Use **AI settings → Profile data export** (JSON backup) regularly. Accounts are never deleted by this project's own code.
- **Administrator code.** It is stored only as a bcrypt hash in a private table, checked by a database function with attempt throttling (5 failures an hour per user). A short numeric code is weak by nature; treat the administrator role as low-security and change the code by updating the hash in the database if it leaks.
- **Sync limitations.** Newest change wins per record. Deleting a record on one device is not propagated to the others. Large histories sync in batches and take longer on the first run.

## Supported hardware and iPadOS

- Designed and tested against the 10.5-inch iPad Pro (A10X) running iPadOS 17.7.11, in portrait and landscape.
- Requires iPadOS 17.0 or later. It is iPad-only.
- CI runs the tests on an iPad simulator running iOS 18.5, because that is what GitHub's hosted runner provides. That is not the same as running on iPadOS 17.7.11 or on the real iPad.

## Building and testing

You do not need a Mac or administrator access. GitHub Actions (`.github/workflows/ios.yml`) runs on a hosted macOS runner with Xcode 16.4 for every push:

1. XCTest unit tests on an iPad simulator (account isolation, optional PINs, the dictionary and spaced repetition, the 13-year course, milestones, cloud client and sync merge rules, speech transcript logic, handwriting sheets, AI failure handling and data snapshots).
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
- Backups are JSON files you move yourself. Cloud sync is optional, last-write-wins and does not propagate deletions of individual records.
- The cloud features have been tested only against stubs and the database's SQL tests, not from the iPad.
- Moving to the App Store would need an Apple Developer account, proper signing and App Review, and a review of the privacy, speech and data-licence terms; the app uses only public iOS APIs, so no code change is expected for that, but it has not been tried.

## Licence and third-party data

The application's source code is released under the **MIT Licence** ([LICENSE](LICENSE)), © 2026 Arthur (art-ship-it). In practice: anyone may use, copy, modify and redistribute the code, including commercially, as long as the copyright and licence notice are kept, and there is no warranty. The credit for the Mandarin Tutor idea and concept is Arthur's and appears in the app (Settings → About) and in [NOTICE.md](NOTICE.md). The licence can be changed by the owner before a first release; copies already published would keep the licence they were published under.

Bundled data carries its own licences, which apply regardless:

- Dictionary: [CC-CEDICT](https://cc-cedict.org/) and [wordfreq](https://github.com/rspeer/wordfreq), both CC BY-SA 4.0. The derived database is shared under the same licence (`MandarinTutor/Resources/Dictionary/DICTIONARY-NOTICE.txt`). ShareAlike applies to the database: if you redistribute it (or the app containing it), keep the credit and share the database under the same licence. It does not apply to the Swift code. See [NOTICE.md](NOTICE.md).
- Stroke order: [Make Me a Hanzi](https://github.com/skishore/makemeahanzi) data derived from Arphic PL fonts, under the Arphic Public License (`MandarinTutor/Resources/StrokeOrder/`).
