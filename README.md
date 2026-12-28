# Flatleaf

A document scanner for Android 8.0 and later, and for iPhone and iPad with iOS 17 and later. It finds the page in a photo, flattens it, cleans it up, reads the text and saves a searchable PDF, all on the device. It has no accounts, ads or purchases, and never goes online.

![Flatleaf's screens: scans, pages, looks, saving, and the dark theme](docs/screens.png)

## Install on Android

Download the APK from [Releases](https://github.com/mevinuu08/flatleaf/releases/latest), open it on the phone and allow installing from that source. It runs on ARM phones (arm64-v8a and armeabi-v7a).

Version 1.3 was tested on Android 11, 14 and 15 test phones without a camera, so live camera scanning has not been tested yet. Importing photos has.

## Install on iPhone or iPad

Apple doesn't let an iPhone install an app straight from a download, and Flatleaf is not in the App Store. There are two ways to put it on your own device with a free Apple account. Either way it stops opening after 7 days until you install it again the same way; your scans stay.

- **With a Mac:** open `ios/Flatleaf.xcodeproj` in Xcode 16 or later. Under *Signing & Capabilities* choose your own team and change the bundle identifier to something of your own, then connect the device and press Run.
- **With a Windows PC or a Mac:** download `Flatleaf-unsigned.ipa` from [Releases](https://github.com/mevinuu08/flatleaf/releases/latest) and install it with a sideloading tool such as AltStore or Sideloadly. These are made by others and ask for your Apple account.

![Flatleaf on iPhone: scans, pages, signing, saving, and the dark theme](docs/screens-ios.png)

The iPhone version has been tested on simulators only: iPhone 17 and iPad with iOS 26, and iPhone SE with iOS 18. Simulators have no camera, so scanning with the camera, the Face ID lock and installing the unsigned file have not been tried on a real device yet.

## About

An original app: the feature list was informed by [a study of how a scanner app works](docs/scanner-app-7.31.5-reverse-engineering.md), but the name, design, algorithms and code are its own.

## Build for Android

    ./build-apk.sh                      # signed release APK -> Flatleaf-1.3.apk
    ./gradlew :app:testDebugUnitTest    # imaging tests; pictures land in app/build/imaging

Needs JDK 17+ and the Android SDK (platform 36), with its path in `local.properties`. On ARM Linux the script uses an emulated `aapt2` from `~/android-toolchain`; pass the same `-Pandroid.aapt2FromMavenOverride` to run `gradlew` directly.

The signing key is not in this repository, so `build-apk.sh` only works with your own. Without one, build a debug APK with `./gradlew :app:assembleDebug`. To sign releases, put a `keystore.properties` next to this file with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`; git ignores it and `*.jks`. Android only installs an update over the app if it is signed with the same key.

## Build for iPhone

    cd ios
    xcodebuild test -project Flatleaf.xcodeproj -scheme Flatleaf -destination 'platform=iOS Simulator,name=iPhone 17'

Needs a Mac with Xcode 16 or later. GitHub's Macs run the same tests on every change (`.github/workflows/ios.yml`) and keep pictures of every screen.

## Where things are

The Android app is in `app/`, the iPhone app in `ios/`. They share the typeface and the test photos, and `ios/Flatleaf/Core` holds the same page finding, looks and PDF writer in Swift. The names below are the Android files; the Swift ones match.

| File | Holds |
|---|---|
| `EdgeFinder.kt` | Finding the page: edges, line voting, choosing the best four-sided frame |
| `Geometry.kt` | Flattening, true page shape, rotating |
| `Filters.kt` | Looks (clean, no shadows, gray, black & white, save ink) and erasing |
| `Pdf.kt` | PDF writer with an invisible text layer; title suggestion |
| `Store.kt` | Documents on disk, undoing deletions, background processing, text recognition, import |
| `Export.kt` | PDF, images, long image and text; sharing and saving |
| `*Screen.kt`, `Ui.kt` | Screens, theme, icons |

A page is stored as its original photo plus a list of edits, so every edit can be changed later.

`make-fixtures.py` draws the test photos. The typeface is Alegreya Sans, under the SIL Open Font License (`FONT-LICENSE-OFL.txt`). Text recognition is Google ML Kit's bundled Latin model on Android and Apple's Vision on iPhone, which also supplies the camera screen there.

## Licence

The code is under the [MIT licence](LICENSE). The Alegreya Sans font files keep their own licence, the SIL Open Font License (`FONT-LICENSE-OFL.txt`), and Google ML Kit is covered by Google's terms.
