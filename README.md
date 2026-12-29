<a href="https://mevinuu08.github.io/flatleaf/"><img src="docs/site/banner.webp" alt="Flatleaf. Take a photo, get a clean page. A free document scanner that keeps everything on your phone."></a>

<p align="center">
<a href="https://github.com/mevinuu08/flatleaf/releases/download/v1.4/Flatleaf-1.4.apk"><img src="docs/site/button-android.png" height="56" alt="Download for Android"></a>&nbsp;
<a href="#install-on-iphone-or-ipad"><img src="docs/site/button-iphone.png" height="56" alt="Get it on iPhone"></a>&nbsp;
<a href="https://mevinuu08.github.io/flatleaf/"><img src="docs/site/button-website.png" height="56" alt="Visit the website"></a>
</p>

Flatleaf finds the paper in a photo, pulls it straight, clears the shadows and saves a PDF you can search. It is free, with no account and no ads, and it never goes online: your scans leave your phone only when you send them.

![Six screens: your scans, crop, look, mark, send or save, and the dark theme](docs/site/screens.webp)

- **Scan or import.** Use the camera, or bring in photos and PDFs you already have.
- **Fix a page.** Crop it, turn it, change its look, or rub out a stain and get clean paper back.
- **Sign it.** Write your name with a finger once, then drag it onto any page.
- **Mark it.** Highlight a line, write a note, or black out what nobody should see. The words under a black box are gone from what you send.
- **Read the words.** Copy text out of a page, or search all your scans for it.
- **Send, save or print.** As a PDF, pictures or plain text. A PDF can be locked with a password.
- **Keep a copy.** Back up every scan to one file, and bring it back on an Android phone or an iPhone.

## Install on Android

For Android 8 or later.

1. On your phone, [download the app](https://github.com/mevinuu08/flatleaf/releases/download/v1.4/Flatleaf-1.4.apk) (22 MB).
2. Open the file from your downloads.
3. If Android asks, allow your browser to install apps, then press Install.

It isn't in the Play Store, which is why Android asks. Version 1.4 was tested on Android 8.1, 9, 10, 14 and 15 test phones without a camera, so live camera scanning has not been tested yet. Importing photos has.

## Install on iPhone or iPad

For iOS 17 or later. Apple doesn't let you install a downloaded app directly, and Flatleaf isn't in the App Store yet, so for now you need a computer:

1. On a Windows PC or a Mac, [download the iPhone file](https://github.com/mevinuu08/flatleaf/releases/download/v1.4/Flatleaf-unsigned.ipa).
2. Install it on your device with a sideloading tool such as AltStore or Sideloadly. These are made by others and ask for your Apple account.
3. With a free Apple account, do this again every 7 days. Your scans stay.

With a Mac you can also [build it in Xcode](docs/building.md#build-for-iphone). The iPhone version has been tested on simulated iPhones and iPads only, so scanning with the camera, the Face ID lock and installing the file have not been tried on a real device yet.

<details>
<summary>See the iPhone screens</summary>
<br>

![Flatleaf on iPhone: pages, one page, marking, signing, sending, and the dark theme](docs/screens-ios.webp)

</details>

## Something not working?

[Tell us what happened](https://github.com/mevinuu08/flatleaf/issues/new). Which phone you have and what you were doing is enough.

## For developers

- [How to build both apps](docs/building.md) and where things are in the code.
- [The study of how a scanner app works](docs/scanner-app-7.31.5-reverse-engineering.md) that informed the feature list. Flatleaf's name, design, algorithms and code are its own.

## Licence

Free under the [MIT licence](LICENSE). The Alegreya Sans font files keep their own licence, the SIL Open Font License ([`FONT-LICENSE-OFL.txt`](FONT-LICENSE-OFL.txt)), and Google ML Kit is covered by Google's terms.

[Back to top](#readme)
