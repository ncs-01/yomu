# Yomu

For people who speak Japanese fluently but can’t read all the kanji. Photograph a book page and read it with furigana. Everything runs on device.
Requires iOS 26 (its Vision document request is the one that reads vertical text).

## Run on an iPhone
1. Xcode → Settings → Accounts: add your Apple ID.
2. Open `Yomu.xcodeproj` → target **Yomu** → Signing & Capabilities → choose your Team.
3. Connect the iPhone, turn on Settings → Privacy & Security → Developer Mode, select it in Xcode, press Run.
4. If iOS blocks the app: Settings → General → VPN & Device Management → trust your certificate.

With a free Apple ID the app stops opening after 7 days; press Run again.

## Using it
- **Live** shows furigana right on the camera view. Press the shutter to freeze the page and tap words.
- **aA** sets the kanji you can already read, by school grade, so furigana appears only on harder words. Tap a bare word and it gets furigana from then on.
- **aA** also sets furigana size; it stays within the blank space between lines unless you turn on **Allow overlap**. Pinch to zoom.
- Tap a word for its reading. If it’s wrong, tap the right one below it, or **Other…** to type it; Yomu remembers. The meaning is below; **日本語** adds a short Japanese definition.
- The translate icon shows the sentence in English (iOS downloads Japanese once). iPhone only, not the Simulator.
- Every kanji word you open joins the **Study** list in Vocabulary, with its line. ✓, on the card or in the list, moves it to **Known**: no furigana from then on. **Clear** empties the list you’re looking at.
- Vocabulary → **⋯** can hide furigana until tapped.
- Swipe the word card down to close it.
- Swipe the page down, or ✕, to go back to the camera.

Run uses the optimised Release build; the Debug one is many times slower on a full page.

## Documentation
- [Design](docs/DESIGN.md): what the app does, the decisions behind it, privacy and known limits
- [Implementation](docs/IMPLEMENTATION.md): how the code works, testing, and what is easy to break

## Layout
- `Yomu/Camera` – preview and in-memory capture
- `Yomu/Live` – live overlay: background reading plus frame-to-frame motion tracking
- `Yomu/Page` – OCR (`PageReader`), geometry (`PageLayout`), ink alignment (`InkAligner`), furigana sizing (`RubyGeometry`) and drawing, zoomable page, word card
- `Yomu/Language` – MeCab/IPADic readings, context clues, kanji levels, JMdict lookup
- `Yomu/Vocabulary` – SwiftData list of looked-up words
- `scripts/build_dictionary.py` – regenerates `jmdict.sqlite`

The Simulator has no camera, so its shutter opens a rendered sample page.

## Credits
JMdict and KANJIDIC2 © EDRDG (CC BY-SA 4.0). Japanese definitions from Wiktionary日本語版 (CC BY-SA 4.0) and Japanese Wordnet © NICT, Francis Bond, Takayuki Kuribayashi. [Mecab-Swift](https://github.com/shinjukunian/Mecab-Swift) (MIT), MeCab (BSD), IPADic.
