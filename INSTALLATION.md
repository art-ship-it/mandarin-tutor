# iPad build and installation

Mandarin Tutor is a standard, native iPadOS application. The app target is iPad-only (`TARGETED_DEVICE_FAMILY = 2`), builds for `arm64`, and has an iPadOS 17.0 minimum deployment target. The iPad Pro 10.5-inch uses arm64, so it does not need a jailbreak-specific binary or entitlement.

The app does not depend on palera1n, Sileo, rootful paths, or jailbreak entitlements. Leave the existing rootless palera1n setup unchanged. Sileo installs jailbreak packages; it is not the installation route for this `.ipa`.

## Build remotely with GitHub Actions

The repository includes `.github/workflows/ios.yml`. It runs on GitHub's hosted `macos-15` runner with Xcode 16.4 when code is pushed, a pull request is opened, or the workflow is started manually from the repository's **Actions** tab. It runs the XCTest scheme on an available iPad simulator, archives the app for generic iOS with `arm64`, and uploads the IPA and test results as separate workflow artifacts. The 10.5-inch iPad simulator is preferred when installed; otherwise, the workflow uses an available iPad simulator.

No Xcode installation, administrator access, Apple account, signing credential, or API key on your Mac is needed to run this workflow. After it completes, open the workflow run in **Actions → Artifacts** and download `mandarin-tutor-unsigned-ipa-<run number>`. XCTest results are also uploaded, including when tests fail. The IPA artifact is unsigned by design; signing and device installation are separate steps below.

The workflow pins Xcode 16.4 on `macos-15`. That toolchain supports the project's iPadOS 17.0 deployment target; the hosted iPad simulator may run a newer iOS version than the deployment target.

## Signing and installation requirements

The remote workflow deliberately does not sign the app and has no Apple credentials configured. The downloaded IPA therefore cannot be installed or launched as-is: iPadOS requires a valid code signature and provisioning. Do not put signing certificates, Apple passwords, provisioning profiles, OpenRouter keys, or other credentials in the repository. If you later choose to add automated signing, keep credentials only in protected GitHub Actions secrets and restrict who can run workflows that access them; signing is not enabled by this workflow.

For personal installation without changing rootless palera1n:

1. Download the unsigned IPA from the GitHub Actions run.
2. Use AltStore Classic with AltServer on a compatible Mac or Windows computer to sign and install the IPA with your Apple account. The computer used for AltServer does not need Xcode. If your M2 Mac cannot install or run AltServer without administrator access, use another computer already able to run AltServer; remote CI does not remove Apple's device-side signing requirement.
3. On the iPad, enable **Settings → Privacy & Security → Developer Mode** if requested, restart and confirm, and trust the developer profile under **Settings → General → VPN & Device Management** if prompted.
4. Refresh the app through AltStore when requested. A free Apple account generally requires refreshing sideloaded apps every seven days and is subject to Apple's provisioning limits. See [AltStore's macOS guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) and [app-refresh details](https://faq.altstore.io/altstore-classic/your-altstore).

This is a conventional signed iPad application, not a jailbreak package. palera1n and Sileo do not sign or install this IPA; leave the existing rootless jailbreak setup unchanged. TrollStore is not suitable for iPadOS 17.7.11: its [upstream supported-version list](https://github.com/opa334/TrollStore#trollstore) ends at iOS 17.0 and excludes 17.0.1 and later.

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
