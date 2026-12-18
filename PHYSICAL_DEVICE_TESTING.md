# Physical iPad verification checklist

Target: 10.5-inch iPad Pro (A10X), iPadOS 17.7.11, Apple Pencil.

The GitHub Actions IPA is unsigned and cannot be installed directly. Complete the separate signing or Sileo installation setup first; do not treat successful CI packaging as an installation test. Back up the iPad and app data before testing updates or package rollback.

## Profiles and privacy

- [ ] Create two learners with different names and PINs; reject an incorrect PIN.
- [ ] Lock, unlock, and switch between profiles. Confirm conversations, vocabulary, homework, progress, writing history, voice transcript, and pending UI state do not cross profiles.
- [ ] Terminate and relaunch the app; confirm profiles, PIN checks, and learning records persist.
- [ ] Export a profile backup, restore it into a different profile, and confirm the destination name/PIN/API key remain unchanged and no other learner's records appear.
- [ ] Delete a test profile and confirm its local data, Keychain key, and notifications are removed.

## Learning and export

- [ ] Use vocabulary search, edits, known/revision controls, flashcards, recall, multiple choice, and spaced-review grading. Check that results change only the active learner's statistics.
- [ ] Generate, save, complete, and reopen AI homework. Verify wrong-answer explanations, scores, deadlines, dictation answer hiding, and saved attempts.
- [ ] Open guided lessons, reading passages, and listening practice in airplane mode; test pinyin/translation controls, playback/replay, and comprehension answers.
- [ ] Use Apple Pencil and finger input in portrait and landscape. Look up supported characters offline, follow the displayed stroke paths, save a drawing, and restore it from history. Confirm the app does not claim to score handwriting or tones.
- [ ] Export vocabulary, homework, dictation, and handwriting PDFs. Inspect Chinese glyphs, A4 page bounds, pagination, student/answer-key separation, share sheet, and AirPrint output.
- [ ] Check dashboard totals and activity against the actual test attempts; confirm empty profiles do not show fabricated progress.

## Network, permissions, and notifications

- [ ] Save different OpenRouter keys for two profiles; verify credentials are not included in exported backups or visible after switching.
- [ ] Test a valid connection, missing/invalid key, unavailable model, rate limit, server error, and loss of connectivity. Confirm actionable errors and retry behavior.
- [ ] Check the provider request contents and privacy disclosure; confirm only the active learner's bounded recent context is sent.
- [ ] Grant and deny microphone and speech-recognition permissions. Test Mandarin and English transcription where available, Mandarin speech playback, interruption, cancellation, and recovery after app suspension.
- [ ] Confirm ordinary transcripts are not presented as tone or pronunciation scores.
- [ ] Enable/deny local notifications; check daily reminders, assignment deadlines, generic lock-screen wording, profile switching, completion, and disabling reminders.

## Device fit, install, and update

- [ ] Exercise every screen at 834 × 1112 points in portrait and landscape, including keyboard, long passages, worksheets, split view if supported, and accessibility text sizing.
- [ ] Check launch time, memory pressure, Pencil responsiveness, offline stroke lookup, and behavior after force-quit, suspension, reboot, and low storage.
- [ ] Record the exact iPadOS, jailbreak/bootstrap, signing method, package version, and install logs.
- [ ] Install, launch from the Home Screen, update in place, verify data preservation, and test rollback. For Sileo, also verify package registration, icon/launch services, rootless paths, signatures, dependencies, and repository metadata.
- [ ] Do not publish a Sileo source or package until every Sileo-specific step above succeeds on this iPad.

## Sileo package: first real install (do this before publishing anything)

Take the package from the latest successful CI run (artifact `mandarin-tutor-rootless-package-<run>`), not from a published source. Back up the iPad first.

- [ ] Confirm the palera1n rootless bootstrap includes `uikittools` (`uicache` exists under `/var/jb/usr/bin`).
- [ ] Install the `.deb` (Sileo can open a downloaded `.deb`, or use `dpkg -i` from a terminal on the iPad). Note any error text exactly.
- [ ] The Mandarin Tutor icon appears on the Home Screen (respring if it does not, and record whether the respring was needed).
- [ ] The app launches and stays open; create a learner and PIN.
- [ ] Save an OpenRouter key, force-quit the app, relaunch, and confirm the key is still saved and a connection test works (this exercises the Keychain entitlements).
- [ ] Create vocabulary, homework and a conversation, then install the *next* CI build over it. Confirm the profile, PIN, key, vocabulary, homework and history are all still present and the `Backups` folder was created.
- [ ] Remove the package, then install it again. Record whether learner data came back. This decides whether removal is safe for learner data on this jailbreak.
- [ ] Reboot. A palera1n jailbreak is semi-tethered: after a full reboot the jailbreak (and Sileo) is gone, so the app is **expected** not to launch until you run palera1n again. That is the jailbreak, not an app fault. After re-jailbreaking, confirm the app launches again and that learners, PINs, vocabulary, homework and the saved OpenRouter key are all still there (the data lives in the app's container and is not touched by the reboot).
- [ ] If anything fails, record the exact symptom, iPadOS and palera1n versions, and any crash log or syslog lines.
