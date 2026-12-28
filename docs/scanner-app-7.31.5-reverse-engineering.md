# Document scanner app 7.31.5 (Android): reverse engineering report

Date: 2026-12-24. Mostly static analysis, plus a short live test of the app in an isolated Android 14 container, using a dummy page and no account. This is a structure and feature analysis, not a security audit.

## The file

| | |
|---|---|
| Package | Withheld; shown as `<vendor>.<app>` below |
| Version | 7.31.5 |
| Source | Third-party APK mirror, XAPK, 259,047,500 bytes |
| XAPK SHA-256 | Withheld (matched the mirror's listing) |
| Base APK SHA-256 | Withheld |
| Contents | Base APK, arm64 native split, 17 language splits |
| Android versions | Minimum SDK 21, target SDK 36 |

**Authenticity.** The v2 and v3 signatures verify cryptographically on all 19 APKs. The signer is the vendor's own certificate, valid from 2010. Another app store's metadata lists the same fingerprint for a 2019 release. The certificate uses a 1024-bit key and SHA-1, both weak by current standards.

## Size and structure

- 16 root DEX files, 52,242 top-level classes. 17,822 of those are under `<vendor>`.
- 458 manifest components: 358 activities, 22 activity aliases, 27 services, 29 receivers, 22 providers. 89 are explicitly exported.
- 70 native libraries for arm64.
- Three layers: Java/Kotlin app, a Flutter module, and C/C++/Rust native engines.

## Main app modules

Class counts under `<vendor>.<app>`, which indicate code size, not importance. Purposes are inferred from package names.

| Area | Packages (classes) |
|---|---|
| Office documents | `office_doc` (960), `pdf` (146), `externalopen` (294), `pic2word` (158) |
| Scanning | `capture` (898), `multiimageedit` (293), `imageconsole` (231), `scanner` (31) |
| Home and lists | `mainmenu` (872), `pagelist` (548), `search` (232) |
| Flutter bridge | `flutter` (611) |
| AI | `csai` (396), `ai` (113), `agent` (60), `aidetect` (52) |
| Sharing and signing | `share` (356), `newsign` (334) |
| Payments | `purchase` (214), plus `<vendor>.<app>.module.market` (1,055) |
| Accounts and sync | `<vendor>.tsapp` (552), `<vendor>.sync` (117) |
| Advertising | `<vendor>.advertisement` (273) |
| Printing | `<vendor>.libprint` (202) |
| Text recognition | `mode_ocr` (140), `ocrapi` (66), `formula` (56) |

## Native engines

Roles come from exported names and, for the libraries that could be decompiled, from their code. Coverage of all 70 libraries is listed at the end of this section.

| Library | Role |
|---|---|
| `libpagescanner` | Page edges, cropping, flattening curved pages, stitching |
| `libscannercs` | Decode, border detection, enhancement, encode |
| `libmagicenhancer` | Shadow removal, finger detection, moiré masking |
| `liboctopus_classifier` | Scene, invoice, clarity and moiré classification |
| `libTAGEngineV2` | Page classification and title suggestion, with an OCR-assisted path |
| `libOCREngine` | On-device text recognition, using a separately loaded model |
| `libTAGEngine` | Older page classifier, corrected with recognized text |
| `libimageprocessor` | Deblurring, edge maps, mosaic (pixelation), Smart Erase clean-up |
| `libenhance4draft`, `libnative-lib` | Cleaning up handwritten drafts: remove background, recolor, resize strokes |
| `libmainstone` | Shared image and file helper used by the app's other libraries |
| `liblongImageStitch` | Joining images into one long picture |
| `libQREngine` | Reading and creating QR codes |
| `libpinyinEngine` | Chinese text to pinyin |
| `libissocket_android` | The app's own network socket layer (connection code not examined) |
| `libad-native-lib` | Advertising and print-image helpers |
| `libpatch_bsdiff`, `libnbitmap` | Applying binary patches; holding bitmaps outside the Java heap |
| `libpdfengine` | Creating PDFs: text, images, links, notes, password |
| `libpdfiumis`, `libpdfium_jni`, `libjbig2enc` | PDF rendering and JBIG2 compression, judging by name. **Packed, so not readable** |
| `libMNN`, `libncnn`, `libCVNN` | Neural network runtimes |
| `libcs_rust` | Rust helper used through `flutter_rust_bridge`: image compression, PNG to JPEG, mosaic masks, MD5 |

Strings in the vision libraries name models such as `classification.mnn`, `detection.mnn`, `handwriting.mnn`, `receipt.mnn`, `shadow_detect.mnn` and `multimodal.mnn`. So scan clean-up and classification code ships on the device. Features that also use a server are covered below.

### How the main algorithms work

Steps come from the order of calls in the code; unnamed helper functions are left out.

- **Curved page border** (`fitCurveBorder`): shrink the photo, run a neural network to get a page mask, clean the mask, trace its outline, reduce it to corners, then fit curves to the edges.
- **Flattening** (`dewarp_process`): build a map of where each pixel should move, resize it, then remap the image.
- **Shadow removal** (`scanet::deshadow`): one neural-network pass, with the result resized back to the page size.
- **Enhance** (`scanet::enhance`): picks a route by mode: shadow removal plus sharpening, or a two-stage network (`scan`) plus color enhancement and sharpening. One route first runs a "document radar" network.
- **Finger removal** (`remove_finger`): a network marks the finger, then OpenCV inpainting fills the area.
- **Moire** (`moire_extract`): a network produces a mask of the pattern.
- **One-tap mode** (`image_silver_bullet`): enhance, then flatten.
- **Two-page book split** (`bookSplitLRBoundary`): find edges, clean them, detect straight lines, then pick the top and bottom boundaries. A newer version replaces the edge step.
- **Page-turn detection** (`turnPageRecognise`): an object detector returns boxes with confidence values, plus a blur score.
- **Long-image stitching** (`image_stitch_silver_bullet`): match feature points (ORB) between frames, skip blurry ones, then join the kept frames.
- **Page classifier** (`TAGEngineV2`): runs three models in turn: page direction, page type, then detection of titles, tables, formulas and handwriting. It returns three label levels, top-3 scores, and a title with its position. It can also classify from recognized text or a title alone.
- **Flat page border** (`DetectBoundLinesColorByModes`): the image is reduced to a 320-pixel working copy, candidate regions are found and sorted, then lines are refined into corners. No neural-network call appears here, unlike the curved border.
- **Black-and-white and color enhancement** (`EnhanceColorImageByModes`): ordinary pixel math, with separate routines for each. The user can cancel midway.
- **Deblurring** (`deblur_process`): split off the color channels, run a neural network, then merge the color back.
- **Edge map** (`get_edgeMap`): Canny edges, or Sobel edges in two directions, thickened and recolored.
- **Smart Erase clean-up** (`refineEraseAny`): works on image files with ordinary resizing and color steps. No model runs here.
- **Scene, clarity, moire and invoice checks** (`liboctopus_classifier`): one small network each. The document-type and receipt checks also use recognized text, with separate "domestic" and "oversea" modes.
- **File name suggestion** (`cs_filename_proposal`): takes the heading from recognized text, then replaces and trims characters. It uses rules, not a model.
- **On-device text recognition** (`libOCREngine`): check page direction, find text lines, recognize them (with separate horizontal, vertical and formula handling), then sort into reading order.

### Native library coverage

| Group | Libraries | Result |
|---|---|---|
| The app's own and shared helpers | 20 | Decompiled |
| Third-party (OpenCV, Flutter engine, MNN, ncnn, WCDB, crash reporters, ad and printer kits, and others) | 37 | Decompiled, identified, not studied in detail |
| Packed with the Ijiami protector: `libpdfiumis`, `libpdfium_jni`, `libjbig2enc` | 3 | Only the small loader is readable. Not unpacked |
| Encryption, anti-tampering and device fingerprinting: `libencryptfile`, `libnative-encrypt`, `libEncryptorP`, `libpglarmor`, `libijm_linker`, `libijmdetect-drisk`, `libsmsdk`, `libgtc4core`, `libnms` | 9 | Left out on purpose |
| `libapp` (Dart code) | 1 | Covered by a Dart tool instead |

The 60 libraries processed contain 126,199 functions: 102,760 were decompiled, 23,211 are simple jumps to other functions, 206 were skipped because their names mark them as encryption or licence code, and 22 failed. Six of the 22 are title-to-label rules in `libTAGEngineV2`.

## Flutter module

`libapp.so` is 44.6 MB, the largest native library. It covers much more than Office: bundled asset packages include `agent`, `translate`, `airead`, `puzzle` (collage), `mosaic`, `doc_desens` (redaction), `lawsuit`, `markdown_document`, `html_document`, `office_graphics_render` and `smart_hardware`. Native Android code still runs the camera and scan pipeline, exposed to Flutter through plugins such as `EnginePlugin`, `DocPlugin` and `AgentPlugin`.

Built with Dart 3.6.2. Names are mostly scrambled, but 4,214 code files and the constant table were recovered. From that table:

- **Translation sampling:** `TranslateCollectDataService` checks a switch, draws a random sample, then sends the "original" and "translated" images.
- **Redaction** is a server job: a streaming text-recognition call, an `ai_recognize` call, then status checks. Detected items include a `pii` (personal information) category.
- **AI reader** can send a reading-behavior sample to a `badcase_flowback` address. The rate received was 5, after at least 5 seconds of reading.

## Third-party code

| Purpose | Observed |
|---|---|
| Advertising | Google Ads, Meta Audience Network, Mintegral, ByteDance/Pangle, Vungle |
| Attribution | AppsFlyer |
| Crash and performance | Crashlytics, Sentry, ByteDance APM Insight |
| Bot and device-risk checks | GeeTest, Ishumei, an `ijm` risk SDK |
| Payments | Google Play Billing; manifest IDs for WeChat Pay, Alipay, Douyin Pay and Huawei |

Being bundled does not show an SDK is active in every region or for paying users.

## Permissions and settings worth knowing

- Camera, microphone, storage/images, precise location, Bluetooth, notifications, biometrics and advertising ID are declared. Most sensitive ones need a prompt before use.
- `usesCleartextTraffic="true"`. A network security config is also present and takes precedence on Android 7+; it was not read, so whether plain HTTP is really allowed is unknown.
- `allowBackup="false"`.
- The app registers for many file types: PDF, Word, Excel, PowerPoint, Markdown, HTML, TXT, PSD, CAD and OFD.

## How a scan is processed

Traced in `<vendor>.<app>.util.ImageProgressClient.executeProgress`. Order of steps per page (several are conditional):

1. Decode the photo into a native image structure.
2. Check text direction, deblur if requested, rotate.
3. Find the page: use supplied corners or detect them, then look for a curved border.
4. Scale down if needed, then crop and flatten.
5. Classify the page scene, if the caller asked for it.
6. Remove moire patterns.
7. Rotate, save the trimmed copy, run optional image detect/extract services.
8. Apply the filter.
9. Adjust brightness, contrast and detail, then save. This is skipped when the filter step already wrote the final file.

If border detection fails in `ScannerUtils.findDefaultRect`, the full image is used. A detected crop is also rejected when its longest side would reach 7,500 pixels.

### Filters

| Index | Internal mode | Name in code | Runs |
|---|---|---|---|
| 0 | -1 | original_drawing | No processing |
| 1 | 15 | brightening | Device |
| 2 | 17 or -11 | enhanced_sharpening | Device |
| 3 | 10 | grayscale | Device |
| 4 | 19 | black_white | Device |
| 5 | 16 | save_ink | Device |
| 6 | -10 | remove_shadows | Device |
| 7 | -12 | Super Filter | Server or device |
| 8 | 8 | Watermark removal | Server |
| 9 | 9 | Handwriting removal | Server |

**Super Filter routing** (`useServerSuperFilterEngine`), first match wins:

1. Forced local, or config `ai_filter_default = 2`: device.
2. Local-only flag set and config value 0: device.
3. Local engine not allowed on this phone: server.
4. Cloud processing off and config value not 3: device.
5. Moire or a finger found in the picture: server.
6. Otherwise: device.

A separate force-server flag can override this. If the server fails, the app falls back to the local engine when allowed, otherwise to an ordinary filter.

Watermark and handwriting removal check a local cache first, then need a network connection. The image goes up and the result comes back as base64.

## Text recognition

- **On-device:** `OCREngine` has constants for about 50 languages. Its model is not in the APK. `LocalOcrEngine` downloads it, checks an MD5 and stores it in the app's private `nativeFile` folder.
- **Cloud:** `ServerOCRStrategy` prepares a compressed copy. The maximum side is server-configured, with a floor of 2,048 pixels. Results return as paragraphs, lines and positions, scaled back to the original image.
- **Choice:** `OCRClient` runs a chain that checks page limits, balance and login, then runs local or server OCR. With no network it can offer local OCR.
- Recognized text is stored in the `images` table (`ocr_result`, `ocr_result_user`, `ocr_paragraph`).

## Page classification and automatic titles

`TAGEngineV2` classifies pages on the device. Its labels include contract, invoice, table, test paper, CV, ID card, passport, driver license, bank card, social security card, household register, marriage and divorce certificates, handwriting and photo.

It returns a `needVLM` flag. When that is set and there is a network connection, `LocalOcrEngine` asks a server vision-language model for a title, using a reduced copy of the page image. In the live test, classification started by itself on the import preview screen.

## Image collection uploads

`SpecialImageCollectNewRunnable` sends copies of page images to the vendor under "experiment" names, in the background and separately from normal sync. The names suggest engine improvement; the code does not state a purpose.

| Trigger | What is sent | Condition in code |
|---|---|---|
| Corners involved in a manual crop | Original page, user corners, engine corners | `trim_image_upload_android = 1` plus edit state |
| Crop and flatten | Original page and flattened result | `trim_image_upload = 1`, a random 50% chance, dewarp feature on |
| Super Filter used | Page before filtering, corners | `super_filter_upload = 1`, daily counter not above 10 |
| ID-card composite corners changed | Original page, both sets of corners | `id_mod_pagescan_image_upload = 1`, plus an internal trim setting and a stored counter |

- All four are controlled by configuration switches. **All four were off (0) in the configuration this install received on 2026-12-24.**
- A shared check, `IPOCheck.o8()`, must pass. In one build/country case it requires the user's cloud-service setting (`key_enable_cloud_service`, off by default) unless a config flag overrides that. In all other cases it returns true.
- No prompt appears in the traced trigger methods. That does not rule out consent elsewhere, such as the privacy policy or first-run screens.

### Smart Erase: upload when you discard (confirmed live)

If you leave Smart Erase with unsaved changes, the app shows "Changes not saved yet / Discard all changes?". Tapping **Discard** calls `collectBadcase`, which sends two images per edited page: the original ("before") and the edited one ("after"), under the key `erase_intellect_android_upload`.

Live results with a dummy page:

| Observation | Run 1 | Run 2 |
|---|---|---|
| App log after tapping Discard | `collectBadcase: size: 1` | `collectBadcase: size: 1` |
| Requests to `/badcase/collect` | 2, both 200 OK | 2 logged, about 10 s and 28 s later |
| Data sent, 8 s idle before the tap | not measured | 0 bytes |
| Data sent, 8 s after the tap | not measured | 201,750 bytes |

- The dummy image was 134,670 bytes, so the measured amount fits one base64-encoded image; the second request came after the measuring window.
- The request bodies were encrypted in transit and not inspected. That they hold the page images comes from the code plus these sizes.
- The code has no switch, account setting or consent check on this path, and the dialog does not mention an upload.
- Separately, just **opening** a page in Smart Erase logged a request to `/sync/watermark_remove`, before any edit was made. The code passes the page image to it.

### Other image uploads

Most other paths use a shared helper, `BadCaseImgUpload`, posting to `/collect/v2` or `/collect/v3`. The helper has no consent check; each caller has its own switch. Values below are what this install received. They may differ by country, account or date.

**Switched on**

| Feature | What the code sends | Setting received |
|---|---|---|
| Photoshop (tampering) detection | An extra copy of the picture, besides the one sent for the check | `ps_detection_upload = 1` |
| AI-image detection | The picture and the result, from the result screen | `ai_pic_check.upload = 1` |
| Image translation | Original and translated pages | on, 500 in 1,000, up to 10 pages |
| Editing text in images | Edited pages, then unedited ones, up to 10 | on, 60 in 1,000 |
| Image to Excel | Page image and recognition data | 29 in 1,000 |
| Image to Word | Page image and recognition data | 4 in 1,000 |
| Formula recognition | Page image, when recognition fails with certain errors | 1,000 in 1,000 |
| Wrong-question papers | Page images | `mistake_question_upload = 1` |

**Switched off:** crop corners, Super Filter, ID-card composite, enhancement, batch border detection, page-type feedback, the per-tool Smart Erase samples, handwriting and watermark removal feedback, page direction, and search feedback.

These uploads were read from code and configuration. Only the Smart Erase one was triggered live.

### Ordinary import, for comparison

Importing and saving the dummy page the normal way logged **no** page upload. Classification ran on the device. About 66 KB left the container during import and 52 KB during saving. Both figures include my own test-tool traffic, and each is smaller than the 135 KB image. The logged calls were for ads and configuration. This was one page, so a sampled upload could still have been missed.

### What the privacy policy says

Policy at the address the app builds (the vendor's own website), last updated December 3, 2026, effective January 2, 2027:

- For document editing, "including adding watermarks, erasing, and merging", it says "we will collect the documents you choose to upload".
- It lists "to improve and develop Our Services" among its purposes.
- For AI features, content is shared with third-party providers "such as Gemini and GPT". It says "We do not use this information to train AI models".
- A keyword search of the page found no mention of uploading discarded edits, and no opt-out specific to page-image samples.

This compares wording with behavior. It is not a legal conclusion.

## Local storage

- SQLite, through WCDB when its library loads and plain Android SQLite otherwise.
- `documents` holds one row per document; `images` holds one row per page, with paths to the raw and processed files, corners, filter and OCR text. `dirs`, `tags` and `mtags` organize them.
- Most rows carry `sync_state`, `sync_version` and `sync_account_id`, so storage is built around cloud sync.
- Other tables cover signatures, e-sign invitations, collaborators, comments, faxes, print jobs, QR history and bank-statement pages.
- An encrypted variant, `cipherdocuments.db`, exists. The preference `key_db_need_encrypt` defaults to false when unset; what sets it was not traced.

## Office and conversion

- **Preview:** local rendering is switched on separately for Word, Excel and PowerPoint, each as a primary or fallback route.
- **Conversion:** PDF to Word/Excel/PowerPoint, and Office to PDF, are server jobs: upload, submit a task, poll for status, download.
- **HTML to PDF** renders locally in a WebView. Remote images in the page must use HTTPS.
- `<vendor>.office` (1,616 classes) is an Office parser whose package layout (`fc`, `ss`, `wp`, `pg`) resembles older open-source Android Office viewers.

## AI features

- The AI tools screen launches tools: chat with documents, convert to Word/Excel/PowerPoint, merge, compress, extract, reorder, encrypt, watermark, erase, e-sign, HD image, AI-image and Photoshop detection.
- The agent is a Flutter client for server tasks (`/ai_agent/commit`, `status`, `cancel`, `history`). Strings show a client-tool mechanism (`client_tool_params`, `client_tool_result`); the one tool name seen next to it is `ask_user`, so it may only ask the user questions. The agent also has voice input over a live connection (`/v1/sync/stt/ws`).
- Legal fact-sorting and education (wrong-question papers, problem solving) are separate workflows.

## Search

- Ordinary search runs SQL `LIKE` queries on the local database. It matches document titles, page titles, page notes and recognized text.
- **AI search is a server feature.** It needs sign-in and premium. The app first syncs documents, then asks the server to build an index (`/ai_search/fast_build`). The search text goes to the server, which returns matching documents.

## Auto backup

- Finds PDF, Word, Excel and PowerPoint files on the phone through Android's file index and imports them. All four types are selected by default.
- The auto-backup switch, `key_switch_auto_backup`, is **off by default** and stored per account.
- Mobile-data backup is a second switch, also off by default.
- MD5 values of files already backed up are stored. The code also handles the case where cloud space is full.

## E-signature

- Signatures can be handwritten, generated, or extracted from a stamp image. PDF, image and scanned documents are supported.
- Signing is backed by the vendor's servers: contacts, invitation links, signature pictures, file commit and release, reports and notarial reports each have their own request.
- Classes for real-name details exist (`RealNameInfoActivity`, `RealNameGuideDialog`). When they are required was not traced.

## Sharing, folders and teams

- Share formats include PDF, images, Word, Office files, email and AirPrint. Compression tools cover images, long images and PDF. PDF compression has an on-device engine path.
- Documents and folders have separate lock screens (`DocEncryptActivity`, `DirEncryptActivity`), with biometric and recovery screens. How the locks are implemented was not examined.
- Shared folders have their own metadata, record, image and revision services. Enterprise code adds employees, invitations and folder permissions.

## Sync structure

Class names show separate services for documents and page images, large files sent in slices, shared folders and e-sign files, plus document recovery. The protocol, conflict handling and authentication were not examined.

## Payments and advertising

- An older, deprecated product list includes weekly, monthly, yearly and "lifetime" premium plans plus a points product. The lifetime entry's web product ID ends in `5Y`. The names do not show what is sold today.
- The `market` module holds first-run offers, discounts, win-back offers for cancelled or expired users, and premium-level screens.
- Ad positions include app launch, home banner, document list, page list, PDF watermark, scan done, share done and shot done. Reward videos can be tied to functions.
- Ad adapters are present for AdMob, Meta, Mintegral, Pangle, Vungle, a generic API source and the app's own ads. Tencent, TouTiao, Xiaomi, Huawei and Ubix are named, but have no adapter package in this build.

- **Device identifier for ads:** `getUpdateMark` in `libad-native-lib` reads the access time of the `/data/data` folder, to the nanosecond. The app stores the value and adds it to ad requests as `update_mark`. A value that precise can help recognize a device. It is used only in builds for stores other than Google Play and the overseas phone-maker stores, and only if a second check passes, which was not fully traced. The tested build identifies itself as "Market" (the Google Play build), where the code uses the standard Google advertising ID instead. A second function reads the phone's boot ID, but no Java code calls it in this version.

## Printing

Supports three printer families in code (`JingJing`, `QuYin`, `Gpy`) over Bluetooth or network, in addition to Android's own print preview.

## Confidence and limits

- **Observed live:** both Smart Erase results, the ordinary import, and the configuration values. One install, no account, one day.
- Observed in decompiled code: the pipeline order, filter routing, OCR paths, upload conditions and database schema.
- Inferred: purposes based on names, and anything described as "suggests".
- All 17,822 vendor classes were decompiled, about 3.8 million lines. 109 method bodies in 105 files could not be rebuilt.
- Decompiled does not mean read line by line. The main features were traced; most interface, purchase and settings code was only mapped by name.
- 57 of the 70 native libraries were decompiled; see the coverage table. Key functions in the app's own libraries were read as call sequences, not line by line. `libscannercs` has scrambled names, so its steps are partly inferred. Dart was read through its constant table, not function by function.
- Not examined: a full list of servers contacted, request signing and encryption, how document locks work, account sync protocol, purchase and entitlement checks, third-party SDK behaviour, and exploitability of any component.
- Features needing an account or payment were not run.

Evidence (analysis records, upload switches, test logs and native pseudocode) is kept separately from this report.
