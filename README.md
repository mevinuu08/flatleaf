# Flatleaf

A document scanner for Android 8.0 and later. It finds the page in a photo, flattens it, cleans it up, reads the text and saves a searchable PDF, all on the phone. It has no accounts, ads or purchases, and no internet permission.

![Flatleaf's screens: scans, pages, looks, saving, and the dark theme](docs/screens.png)

## Install

Download the APK from [Releases](https://github.com/mevinuu08/flatleaf/releases/latest), open it on the phone and allow installing from that source. It runs on ARM phones (arm64-v8a and armeabi-v7a).

Version 1.3 was tested on Android 11, 14 and 15 test phones without a camera, so live camera scanning has not been tested yet. Importing photos has.

An original app: the feature list was informed by [a study of how a scanner app works](docs/scanner-app-7.31.5-reverse-engineering.md), but the name, design, algorithms and code are its own.

## Build

    ./build-apk.sh                      # signed release APK -> Flatleaf-1.3.apk
    ./gradlew :app:testDebugUnitTest    # imaging tests; pictures land in app/build/imaging

Needs JDK 17+ and the Android SDK (platform 36), with its path in `local.properties`. On ARM Linux the script uses an emulated `aapt2` from `~/android-toolchain`; pass the same `-Pandroid.aapt2FromMavenOverride` to run `gradlew` directly.

The signing key is not in this repository, so `build-apk.sh` only works with your own. Without one, build a debug APK with `./gradlew :app:assembleDebug`. To sign releases, put a `keystore.properties` next to this file with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`; git ignores it and `*.jks`. Android only installs an update over the app if it is signed with the same key.

## Where things are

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

`make-fixtures.py` draws the test photos. The typeface is Alegreya Sans, under the SIL Open Font License (`FONT-LICENSE-OFL.txt`). Text recognition is Google ML Kit's bundled Latin model.

## Licence

The code is under the [MIT licence](LICENSE). The Alegreya Sans font files keep their own licence, the SIL Open Font License (`FONT-LICENSE-OFL.txt`), and Google ML Kit is covered by Google's terms.
