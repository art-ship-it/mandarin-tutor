# iPad build and installation

Mandarin Tutor is a native iPadOS application. The app target is iPad-only (`TARGETED_DEVICE_FAMILY = 2`), builds for `arm64`, and has an iPadOS 17.0 minimum deployment target. The iPad Pro 10.5-inch uses arm64.

The preferred installation route for the target iPad is a palera1n rootless `.deb` installed and updated through Sileo. That distribution route is still under investigation: this repository does not yet contain a `.deb`, and no package has been installed or updated on the physical iPad. A normal IPA cannot be made Sileo-compatible merely by placing it inside a Debian archive; package layout, signing, app registration, launch and update behavior all need end-to-end verification.

## Build remotely with GitHub Actions

The repository includes `.github/workflows/ios.yml`. It runs on GitHub's hosted `macos-15` runner with Xcode 16.4 when code is pushed, a pull request is opened, or the workflow is started manually from the repository's **Actions** tab. It runs the XCTest scheme on an available iPad simulator, archives the app for generic iOS with `arm64`, and uploads the IPA and test results as separate workflow artifacts. The 10.5-inch iPad simulator is preferred when installed; otherwise, the workflow uses an available iPad simulator.

No Xcode installation, administrator access, Apple account, signing credential, or API key on your Mac is needed to run this workflow. After it completes, open the workflow run in **Actions → Artifacts** and download `mandarin-tutor-unsigned-ipa-<run number>`. XCTest results are also uploaded, including when tests fail. The IPA artifact is unsigned by design; signing and device installation are separate steps below.

The workflow pins Xcode 16.4 on `macos-15`. That toolchain supports the project's iPadOS 17.0 deployment target; the hosted iPad simulator may run a newer iOS version than the deployment target.

## Sileo / palera1n rootless installation status

TrollStore is not a viable route for iPadOS 17.7.11: its [upstream supported-version list](https://github.com/opa334/TrollStore#trollstore) ends at iOS 17.0 and excludes 17.0.1 and later.

The [palera1n project](https://github.com/palera1n/palera1n) lists A8–A11 devices, including the 10.5-inch iPad Pro, and iPadOS 15 and later in its supported-device documentation. [Sileo](https://github.com/Sileo/Sileo) is an iOS package manager, and [Procursus](https://github.com/ProcursusTeam/Procursus) provides a modern Apple-platform bootstrap. Those upstream facts establish platform context, not that this app's package is installable.

The app must be packaged specifically for the palera1n rootless environment, then registered with iPadOS so its icon and launch services work. The package also needs a signing strategy that the target jailbreak accepts. Install, launch, in-place update, data preservation, and rollback have not yet been verified on the target hardware; therefore this repository does not claim that a Sileo source or `.deb` is ready.

Do not install an unverified package or add an unverified repository to Sileo. The remaining verification requires the actual iPad, its palera1n/Sileo environment, and a test package built for that environment. No administrator access on the Mac is assumed; builds continue on GitHub-hosted macOS runners.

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
