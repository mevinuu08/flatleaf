# Building Flatleaf

The Android app is in `app/`, the iPhone and iPad app in `ios/`.

## Build for Android

    ./build-apk.sh                      # signed release APK -> Flatleaf-1.4.apk
    ./gradlew :app:testDebugUnitTest    # imaging, PDF and backup tests; pictures land in app/build/imaging

Needs JDK 17+ and the Android SDK (platform 36), with its path in `local.properties`. On ARM Linux the script uses an emulated `aapt2` from `~/android-toolchain`; pass the same `-Pandroid.aapt2FromMavenOverride` to run `gradlew` directly.

The signing key is not in this repository, so `build-apk.sh` only works with your own. Without one, build a debug APK with `./gradlew :app:assembleDebug`. To sign releases, put a `keystore.properties` in the top folder with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`; git ignores it and `*.jks`. Android only installs an update over the app if it is signed with the same key.

## Build for iPhone

    cd ios
    xcodebuild test -project Flatleaf.xcodeproj -scheme Flatleaf -destination 'platform=iOS Simulator,name=iPhone 17'

Needs a Mac with Xcode 16 or later. GitHub's Macs run the same tests on every change (`.github/workflows/ios.yml`) and keep pictures of every screen.

To put it on your own device, open `ios/Flatleaf.xcodeproj` in Xcode. Under *Signing & Capabilities* choose your own team and change the bundle identifier to something of your own, then connect the device and press Run. With a free Apple account it stops opening after 7 days until you do this again; your scans stay.

## Where things are

The two apps share the typeface and the test photos, and `ios/Flatleaf/Core` holds the same page finding, looks, PDF writer and backup format in Swift. `backup-android.zip` and `backup-iphone.zip` in `app/src/test/resources` were each written by one app; the tests of both apps read both. The names below are the Android files; the Swift ones match.

| File | Holds |
|---|---|
| `EdgeFinder.kt` | Finding the page: edges, line voting, choosing the best four-sided frame |
| `Geometry.kt` | Flattening, true page shape, rotating |
| `Filters.kt` | Looks (clean, no shadows, gray, black & white, save ink) and erasing |
| `Pdf.kt` | PDF writer with an invisible text layer; title suggestion |
| `Locked.kt` | Locking a PDF with a password (AES-256, as in ISO 32000-2) |
| `Backup.kt` | The backup file: an uncompressed ZIP that both apps read and write |
| `Store.kt` | Documents on disk, undoing deletions, background processing, text recognition, import |
| `Export.kt` | PDF, images, long image and text; sharing, saving and printing |
| `*Screen.kt`, `Ui.kt` | Screens, theme, icons |

A page is stored as its original photo plus a list of edits, so every edit can be changed later.

`make-fixtures.py` draws the test photos. The typeface is Alegreya Sans, under the SIL Open Font License (`FONT-LICENSE-OFL.txt`). Text recognition is Google ML Kit's bundled Latin model on Android and Apple's Vision on iPhone, which also supplies the camera screen there.

## The website

`docs/index.html` is the page at https://mevinuu08.github.io/flatleaf/, with its pictures and fonts in `docs/site`. GitHub publishes it on every push to `main`. The Android screens in it are from version 1.4, showing drawn sample photos.
