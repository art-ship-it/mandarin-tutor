# iPad build and installation

Mandarin Tutor is a native iPadOS application. The app target is iPad-only (`TARGETED_DEVICE_FAMILY = 2`), builds for `arm64`, and has an iPadOS 17.0 minimum deployment target. The iPad Pro 10.5-inch uses arm64.

The preferred installation route for the target iPad is a palera1n rootless `.deb` installed and updated through Sileo. The package, the repository generator, the update logic and their automated checks are implemented in `packaging/rootless/`. **None of it has been installed on the physical iPad yet, and the repository has not been published**, so nothing here is a verified installation instruction until [PHYSICAL_DEVICE_TESTING.md](PHYSICAL_DEVICE_TESTING.md) has been completed. A normal IPA cannot be made Sileo-compatible by placing it inside a Debian archive; the package is built as described below.

## Build remotely with GitHub Actions

The repository includes `.github/workflows/ios.yml`. It runs on GitHub's hosted `macos-15` runner with Xcode 16.4 when code is pushed, a pull request is opened, or the workflow is started manually from the repository's **Actions** tab. It runs the XCTest scheme on an available iPad simulator, archives the app for generic iOS with `arm64`, and uploads the IPA and test results as separate workflow artifacts. The 10.5-inch iPad simulator is preferred when installed; otherwise, the workflow uses an available iPad simulator.

No Xcode installation, administrator access, Apple account, signing credential, or API key on your Mac is needed to run this workflow. After it completes, open the workflow run in **Actions → Artifacts** and download `mandarin-tutor-unsigned-ipa-<run number>`. XCTest results are also uploaded, including when tests fail. The IPA artifact is unsigned by design; signing and device installation are separate steps below.

The workflow pins Xcode 16.4 on `macos-15`. That toolchain supports the project's iPadOS 17.0 deployment target; the hosted iPad simulator may run a newer iOS version than the deployment target.

## Sileo / palera1n rootless package

TrollStore is not a viable route for iPadOS 17.7.11: its [upstream supported-version list](https://github.com/opa334/TrollStore#trollstore) ends at iOS 17.0 and excludes 17.0.1 and later.

The [palera1n project](https://github.com/palera1n/palera1n) lists A8–A11 devices, including the 10.5-inch iPad Pro, and iPadOS 15 and later. [Sileo](https://github.com/Sileo/Sileo) is the package manager and [Procursus](https://github.com/ProcursusTeam/Procursus) provides the rootless userland.

### How the package works

The app is not an IPA inside a `.deb`. The build:

1. Takes the app bundle from the CI archive (unsigned, `arm64`, iPad-only).
2. Removes any Xcode signature and provisioning data and signs the executable with `ldid` using `packaging/rootless/entitlements.plist`.
3. Places it at `/var/jb/Applications/MandarinTutor.app` inside an `iphoneos-arm64` Debian package (`art.shipit.mandarintutor`, version `<marketing version>-<build number>`, `Depends: firmware (>= 17.0)`). Every file is owned by root, and nothing is installed outside `/var/jb`.
4. `postinst` registers the app with the Home Screen using `uicache -p`, so its icon appears. `prerm` runs `uicache -u` only on removal. Maintainer scripts never delete files.

The entitlements are only `application-identifier` and `keychain-access-groups`, both set to the bundle identifier. They give the Keychain a stable identity so API keys stay readable after updates. The app is **not** unsandboxed: no `no-sandbox`, `no-container` or `platform-application` entitlement is used. Per the `uicache` source in [uikittools-ng](https://github.com/ProcursusTeam/uikittools-ng), an app without those entitlements is registered with a normal data container keyed by its bundle identifier, and unregistering an app does not touch that container.

### Updates and learner data

- Learner profiles, PIN hashes, settings, vocabulary, homework and history live in the app's data container, not in the package. Installing a newer package replaces only the app bundle, and removing or purging the package leaves the container in place.
- Package versions must increase. Raise `CURRENT_PROJECT_VERSION` (and `MARKETING_VERSION` for visible releases) in the Xcode project before each release. CI checks that a new build sorts after earlier ones using Debian's version rules, and the publish workflow refuses a version that is not newer than what is already published.
- On the first launch of a new app version, the app copies its database, with its write-ahead log, into a `Backups` folder beside it (three most recent copies are kept) before the database is migrated. The live database is never deleted or replaced by the app. If an older version meets data saved by a newer one, the app shows a message and leaves the data untouched.
- The Keychain identity is pinned in a test so it cannot change by accident.

### What is checked automatically

`packaging/rootless/ci-check.sh` runs in CI for every push, on the macOS runner with the real Homebrew `ldid`. It:

1. Runs the packaging unit tests (they use a stand-in `ldid` that writes a real Mach-O code signature, so they run the same on Linux and macOS).
2. Builds the real archived app into a package and prints what `ldid -e` and `ldid -h` report for the signed executable.
3. Validates the package: Debian structure, the `iphoneos-arm64` architecture, required fields, version format, script shebangs, that scripts never delete files, `uicache` registration and removal, root ownership, payload paths, bundle identifier, iPad-only, minimum iPadOS, `arm64` Mach-O, and icon.
4. Verifies the signature **without trusting `ldid`'s own report**. `rootless_tools.py` reads the code signature out of the executable itself and requires that: a signature exists; every page hash in the CodeDirectory matches the file; the CodeDirectory seals the XML entitlements blob and the DER entitlements blob; the XML entitlements equal exactly `application-identifier` and `keychain-access-groups` for `art.shipit.MandarinTutor`; and the DER entitlements (the form iOS 15 and later read) decode to the same set. Exit code zero from the signing command is never treated as proof.
5. Builds a second, later version and checks it sorts as an update, then builds a repository (`Release`, `Packages`, `.gz`, `.bz2`, `.xz`, MD5/SHA1/SHA256 hashes, Sileo native depictions, icons) and validates every hash and size.

A separate Linux job installs, upgrades, downgrades, removes and purges the package with the real `dpkg` and checks that data outside the package is untouched.

**A finding worth knowing.** Apple's `codesign` on the macOS runner reports "invalid entitlements blob" for the `ldid` signature. The dumped blobs show why: `ldid` writes the DER entitlements as a bare ASN.1 SET of key/value pairs, while Apple's own tool writes an APPLICATION 16 wrapper holding a version number and the dictionary. Both decode to identical entitlements. Whether iPadOS 17.7.11 on a palera1n rootless jailbreak honours `ldid`'s form is **unknown**: this is the `ldid` that jailbreak packaging normally uses, but nothing here has been observed on the iPad. That is why launching the app and saving a Keychain item are the first items in the physical checklist, and why the CI log still prints `codesign`'s opinion (informational only).

### What cannot be checked without the iPad

These are the real risks. Each has a line in [PHYSICAL_DEVICE_TESTING.md](PHYSICAL_DEVICE_TESTING.md):

- That the iPad accepts the `ldid`-signed app and it launches from the Home Screen.
- That the Keychain accepts the entitlements (saving and reading an API key after a restart and after an update).
- That the data container survives a remove and reinstall on this jailbreak.
- That `uicache` and `uikittools` are present in your Sileo/palera1n setup.

**If the app is rejected at launch or Keychain access fails**, the technical fallback is a different entitlement set (for example `platform-application` plus `com.apple.private.security.no-container`, which stores data under `/var/mobile` instead of a container). That changes where data lives, so it would be a deliberate change made and tested on its own, never mixed with an update of existing data. Report the exact symptom and the iPad's syslog or crash report first.

### Publishing (needs your approval; not done)

Nothing is published and the repository is not enabled for GitHub Pages. When you approve:

1. Merge the pull request into `main` (GitHub only lets a manually started workflow run once its file is on the default branch).
2. In the repository's **Settings → Pages**, set the source to **GitHub Actions**.
3. In **Actions → Publish Sileo repository → Run workflow**, type `PUBLISH` in the confirmation box.
4. The workflow archives the app, builds and validates the package, keeps every previously published version, checks the new version is newer, and deploys `https://art-ship-it.github.io/mandarin-tutor/`.
5. In Sileo: **Sources → +**, enter that URL, find **Mandarin Tutor**, tap **Install**, then open it from the Home Screen. Later versions show up as updates in Sileo.

The repository is public, so publishing makes the app and its bundled data downloadable by anyone. Read the licence notes in the README first.

## Signed IPA fallback

The remote workflow deliberately does not sign the app and has no Apple credentials configured. Its unsigned IPA cannot be installed or launched as-is: iPadOS requires a valid code signature and provisioning. Do not put signing certificates, Apple passwords, provisioning profiles, OpenRouter keys, or other credentials in the repository.

If Sileo packaging proves unsuitable, a conventionally signed IPA is a separate fallback. It can be installed with a compatible sideloading tool such as AltStore, but requires Apple signing/provisioning and is not the currently verified installation method. AltStore refresh and provisioning limits apply to free Apple accounts; see [AltStore's macOS guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) and [app-refresh details](https://faq.altstore.io/altstore-classic/your-altstore). A computer used for AltServer does not need Xcode, but remote CI does not remove Apple's device-side signing requirement.

## Export a development-signed IPA locally

This optional path requires Xcode and Apple signing on a Mac. It is not needed for GitHub Actions builds.

1. Install Xcode, open it once, and complete its normal first-run setup and license prompt yourself. Add your Apple account in Xcode Settings.
2. Connect and trust the iPad. In Xcode, select the `MandarinTutor` scheme and confirm the app target uses **Automatically manage signing** with your Apple Developer team. Keep the existing bundle identifier `art.shipit.MandarinTutor`.
3. Find the 10-character Team ID in your Apple Developer account or Xcode account settings, then run from the repository root:

   ```sh
   DEVELOPMENT_TEAM=YOURTEAMID bash scripts/export-ipa.sh
   ```

   Xcode archives the Release app for a generic iOS device and exports a development-signed IPA under `build/ipa/<timestamp>/export/`. Automatic signing may ask Xcode to register the connected iPad and create or update its development provisioning profile. The script does not install anything on the device. For the equivalent Xcode Organizer flow, see [Apple’s archive guide](https://developer.apple.com/documentation/xcode/creating-an-archive-of-your-app).

The export requires Xcode and an Apple signing team. A free Apple account is suitable for personal development signing, with Apple’s provisioning limits; an Apple Developer Program membership supports broader registered-device distribution. Do not publish the IPA as an App Store build: this project has not been submitted to App Review.

Alternatively, with Xcode installed and the iPad connected, select it as Xcode's run destination and press **Run**. Xcode installs the app using the configured development signing.

## Compatibility and verification

The project is configured for a native arm64 iPad build with an iPadOS 17.0 minimum deployment target. GitHub Actions performs the build and automated tests remotely; successful workflow artifacts are evidence of CI build/test results, not a claim that the IPA has been signed or installed on the actual iPad. Device installation still requires Apple signing and must be verified on the target iPad.

The writing lab bundles offline stroke-order graphics from [Make Me a Hanzi](https://github.com/skishore/makemeahanzi), revision `bddc96d41bef78427ed0e034e9f7e31d71fd1b92`. The app includes the Arphic Public License and source notice with the data. Guides follow Mainland China order; the dataset does not cover every character or regional variant. Handwriting remains unscored because the app does not have validated handwriting-recognition technology.
