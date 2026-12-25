# Yomu

Photograph a Japanese book page and read it with furigana; tap words for definitions. Everything runs on device.
Requires iOS 26 (its Vision document request is the one that reads vertical text).

## Run on an iPhone
1. Xcode → Settings → Accounts: add your Apple ID.
2. Open `Yomu.xcodeproj` → target **Yomu** → Signing & Capabilities → choose your Team.
3. Connect the iPhone, turn on Settings → Privacy & Security → Developer Mode, select it in Xcode, press Run.
4. If iOS blocks the app: Settings → General → VPN & Device Management → trust your certificate.

With a free Apple ID the app stops opening after 7 days; press Run again.

## Using it
- **Live** shows furigana right on the camera view. Press the shutter to freeze the page and tap words.
- **aA** sets furigana size; it stays within the blank space between lines unless you turn on **Allow overlap**. Pinch to zoom.
- Tap a word, then the translate icon, for its sentence in English (iOS downloads Japanese once). iPhone only, not the Simulator.
- The ✓ on a word card, or the checklist button, marks kanji words as known: no furigana from then on. On later pages they get a dot; tap to test yourself.
- Swipe the word card down to close it.
- Swipe the page down, or ✕, to go back to the camera.

Run uses the optimised Release build; the Debug one is many times slower on a full page.

## Layout
- `Yomu/Camera` – preview and in-memory capture
- `Yomu/Live` – live overlay: background reading plus frame-to-frame motion tracking
- `Yomu/Page` – OCR (`PageReader`), geometry (`PageLayout`), ink alignment (`InkAligner`), furigana sizing (`RubyGeometry`) and drawing, zoomable page, word card
- `Yomu/Language` – MeCab/IPADic readings, JMdict lookup
- `Yomu/Vocabulary` – SwiftData word list and flashcards
- `scripts/build_dictionary.py` – regenerates `jmdict.sqlite`

The Simulator has no camera, so its shutter opens a rendered sample page.

## Credits
JMdict © EDRDG (CC BY-SA 4.0). [Mecab-Swift](https://github.com/shinjukunian/Mecab-Swift) (MIT), MeCab (BSD), IPADic.
