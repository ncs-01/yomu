# Implementation

How the code works. For what the app does and why, see [DESIGN.md](DESIGN.md).

SwiftUI for screens, UIKit and Core Animation for the page and Live view, SwiftData for storage. Swift 5 language mode, iOS 26.

## Map

| Folder | Main types | Job |
|---|---|---|
| `Yomu/` | `RootView`, `PrivacyCover` | Switches between camera and page; covers the screen in the background |
| `Yomu/Camera` | `CameraModel`, `CameraScreen` | Capture session, photo, Live frames |
| `Yomu/Live` | `LiveReader`, `LiveSession`, `LiveView`, `Thumbnail` | Background reading and motion tracking |
| `Yomu/Page` | `PageReader`, `InkAligner`, `PageLayout`, `RubyGeometry`, `RubyLayer`, `PageCanvasView`, `PageSession`, `WordCard` | Image to positioned words, and the frozen page |
| `Yomu/Language` | `TextAnalyzer`, `DictionaryStore`, `FuriganaAligner`, `WordClass`, `ContextReadings`, `KanjiLevel`, `MisreadFixer` | Splitting, readings, definitions, levels |
| `Yomu/Vocabulary` | `LookedUpWord`, `ReadingCorrection`, `KnownWords`, `VocabularyScreen` | Storage and review |

"Ruby" in the code means furigana.

## From image to furigana

`PageReader.read(_:)` turns a `CGImage` into `[PageWord]`. The frozen page and Live mode both use it.

```mermaid
flowchart TD
    A[CGImage] --> B[Vision: lines and character boxes]
    A --> C[InkAligner: grey pixels]
    B --> D[Drop furigana already printed]
    D --> E[Align boxes to the ink]
    C --> E
    E --> F[Fit the lean of the print]
    E --> G[Group lines into paragraphs]
    G --> H[TextAnalyzer: words and readings]
    H --> I[Place readings over their kanji]
    I --> J[Measure free space]
    J --> K[PageWord list]
    F --> K
```

1. **Recognise.** `RecognizeDocumentsRequest` gives lines and a box for each character. Boxes under 1 px are skipped, since later steps divide by their size.
2. **Drop printed furigana.** Kana-only lines at most 62% as thick as the median kanji line are removed.
3. **Align.** Vision's boxes can sit up to a fifth of a character off the print. `InkAligner` slides each across its line to centre on the ink, using a few neighbours to steady it, then smooths the direction along the line. It runs three passes, because boxes on a curved page start too far off for one.
4. **Fit the lean.** Strokes look sharpest when sampled along their true lean. Each group of up to 8 characters scores a range of leans, and one plane `t = a + b·x + c·y` is fitted to the whole page, because perspective changes gradually and single groups are noisy. The page counts as square unless leaning scores at least 1.5% better.
5. **Group.** `PageLayout.paragraphs` joins consecutive lines by direction, size, gap and indent, so words that wrap are analysed whole.
6. **Analyse.** See [Language](#language).
7. **Place.** `FuriganaAligner` splits a reading over its kanji (食べ物 → 食=た, 物=もの). If the kanji wrap onto a new line, the reading is shared out.
8. **Measure.** `measureRoom` finds the blank space toward the next line and to the readings on either side. The page's median gap is also a limit, which keeps sizes even.

### The second look

`PageSession.read` shows the result of `PageReader.print(in:)` first, then replaces it with `reread`. That cuts the photo into strips of up to four lines and recognises each at full detail. `PageLayout.improved` swaps in a line only if it sits in the same place, is about as long and mostly agrees. Lines are swapped whole, never character by character: Vision spaces its boxes evenly, so one dropped kanji shifts all the boxes after it.

Print under 50 px on lines over 24 characters is read in two halves that share five characters; `PageLayout.join` finds where the texts agree. If a line can't be joined, the strip is read whole.

`MisreadFixer` then settles doubts by `TextAnalyzer.strain`, which counts unknown words and stray single kanji. Where the passes differ it takes the version with less strain, and it tries look-alike kanji where strain is high.

An open word card follows its word (`followSelection`), and words the first pass misread leave the study list. Live mode doesn't reread.

`PageReader.Print` keeps the recognised lines, so a corrected reading redoes only the language work.

### Coordinates

Everything in `PageWord` is in image pixels with the origin at the top left. Views multiply by their own scale.

`Quad` corners are named by **reading direction**, not by position on the page: `topLeft → topRight` runs along the text, and the top edge is where furigana goes. For vertical text that means the "top" edge is on the right. The same code therefore handles both directions, and `offset(from:to:)` returns `(along, across)`.

## Furigana size and drawing

`RubyGeometry` is pure arithmetic, so its rules can be tested without drawing.

- The wanted size is the setting (0.4–1.0, default 0.8) times the print size.
- It is capped at 95% of the gap to the next line, unless **Allow overlap** is on. On the frozen page the cap never goes under 10 pt, as long as that covers no more than 12% of a character of the next line. It never goes below a quarter of the print size.
- Only words that show furigana count as neighbours (`measureSpaces`), so hiding easy ones gives the rest more room.
- A long reading may lean over neighbouring kana, up to halfway to the next reading. After that it is condensed, and then shrunk.

`RubyLayer` draws one reading with Core Text: a white halo, then the text. Text is always drawn along +x and then rotated, with vertical glyph forms for vertical lines. `PageCanvasView` redraws the layers after zooming so they stay sharp.

## Live mode

Reading a page takes far longer than one camera frame. `LiveReader`, an actor, reads in the background and tracks motion in between.

```mermaid
flowchart TD
    F[New frame] --> T[Track motion since the last frame]
    T --> M{Does the picture match<br/>the page that was read?}
    M -->|yes| S[Show furigana, moved to fit]
    M -->|no, two frames in a row| H[Hide furigana]
    S --> D{Reading due,<br/>picture steady?}
    H --> D
    D -->|yes| R[Read this frame in the background]
    R --> A[Becomes the new anchor]
```

The **anchor** is the last frame that was read, with its words. Each step's motion is multiplied into a running pose, so `pose × anchor.pose⁻¹` maps the anchor onto the current frame.

**Checking matches.** Vision's `TrackHomographicImageRegistrationRequest` reports full confidence even between unrelated pages, and exactly no movement when it gives up. Its confidence is useless here, so `Thumbnail` compares small grey copies of the two frames. In testing the same page scored at least 0.6 and different pages at most 0.4; the cut-off is 0.5. A claim of exactly no movement needs 0.9. If tracking slipped but the page is the same, the frame is lined up with the anchor again directly.

**Vision's transform** maps the new frame to the *old* one, in pixels with y up. `LiveReader.step` inverts it and converts to 0…1 with y down.

**When a page is read:**

| Situation | Reads again |
|---|---|
| Nothing matches | At once, when steady |
| Page moved by more than 12% of the frame | When steady |
| Last reading came from a moving frame | After 0.3 s |
| Otherwise | After 2.5 s, or 6 s when the phone is hot |

"Steady" means under 2% movement since the previous frame. If furigana has been hidden for 0.4 s while tracking works (1 s if not), a moving frame is read anyway. Blank views are skipped. One failed reading changes nothing; three in a row clear the furigana.

**Steady sizes.** Each reading measures the page slightly differently. `PageLayout.keepSizes` carries sizes over for words already on screen, unless the new measurement clearly disagrees.

**Drawing.** `LiveView` shows the same frame the furigana was placed for, instead of the preview layer, which runs slightly ahead. One perspective transform moves the whole overlay.

## Camera

- `CameraModel` configures the session on its own queue, so the interface never waits for it.
- It uses the wide lens only. The zoom is worked out from the lens's minimum focus distance, so that a paperback page fills the screen from where the lens can focus.
- A capture waits up to 0.4 s for focus, then freezes the preview and takes an uncompressed photo when the format allows it. Rotation is applied to the pixels, so OCR and the picture agree.
- Live frames come from a video output that is off unless Live is running. Only the newest frame is kept.
- `PageReader.warmUp()` runs after the preview appears. It reads real text, because Vision doesn't load its models for a blank image.

## Language

`TextAnalyzer` is an actor that owns both the tokenizer and the dictionary.

1. **Split.** MeCab with IPADic gives words, dictionary forms and readings. `TaggedIPADic` replaces the package's part-of-speech mapping, which files adjectives under adverbs. The package has no auxiliary case, so `.symbol` stands in for it.
2. **Rejoin.** IPADic splits compounds too finely and can then misread them (特化 as とく + か). Two to four neighbouring words that form a JMdict entry are joined, with the dictionary's reading if the joined one is unknown or much rarer.
   After that, `rejoiningKanji` takes each unbroken run of kanji and finds the fewest common dictionary words that cover it, and `attachingAffixes` keeps 主, 的 and the like with their word.
3. **Adjust.** If the same dictionary entry has a far more common reading, that one is used (日本人: にほんじん, not にっぽんじん).

4. **Settle.** With the whole sentence known, `settleReadings` applies the reader's corrections first (`Correction.reading` weighs them), then `ContextReadings`: a table of clue words for common double readings. To add a word, list its readings with clues; the one without clues is the default.
5. **Grade.** `DictionaryStore.level` gives the school grade needed. `KanjiInfo.composes` checks that the reading is made of the kanji's own, allowing for sound changes (ひと → びと, がく → がっ).

`DictionaryStore.lookup` ranks entries: matching reading first, then part of speech, then JMdict's frequency marks, with small corrections for words printed in kana.

### Dictionary file

`Yomu/Resources/jmdict.sqlite` is read-only and has four tables:

- `entries(id, senses, usually_kana)`, with senses as JSON
- `forms(text, reading, entry, score, is_kanji)`, one row for each spelling and reading
- `kanji(char, grade, readings)`, the 2,136 school kanji from KANJIDIC2
- `japanese(text, reading, gloss)`, one short Japanese definition

To rebuild it, follow the steps at the top of `scripts/build_dictionary.py`.

The part-of-speech labels in that script and in `WordClass.matches` must agree.

## Storage

| Where | What |
|---|---|
| SwiftData `LookedUpWord` | key, term, reading, meaning, Japanese definition, phrase, date, known or not |
| SwiftData `ReadingCorrection` | dictionary form, reading, neighbouring words, date |
| UserDefaults | `rubySize`, `allowsOverlap`, `kanjiLevel`, `showsMeaning`, `showsJapanese`, `readingMode`, `liveMode`, `translatesSentences` |

`PageWord.knownKey` is the dictionary form plus the readings of its kanji, so 泣い and 泣く share a key while 角 (かど) and 角 (つの) don't.

New model properties need a default value, or existing words won't open. `SavedWord`, `KnownWord` and `ShownWord` are from earlier versions; `LookedUpWord.adoptOldWords` moves them into the one list at launch, and `testOldWordsAreAdopted` covers it.

## Translation

`SentenceTranslator` keeps one Apple Translation session and remembers results in memory. If Japanese isn't installed, `SentenceTranslation` uses `translationTask`, which lets iOS offer the download. It doesn't work in the Simulator.

## Building and testing

The Run action uses the Release build, because Debug is many times slower on a full page. Tests use Debug. New files inside the existing folders are picked up without editing the project.

```sh
xcodebuild test -project Yomu.xcodeproj -scheme Yomu \
  -destination 'platform=iOS Simulator,name=SIMULATOR_NAME'
```

Add `-only-testing:YomuTests` to skip the slower interface tests.

- **Unit tests** cover readings, layout, sizing, Live mode and storage. Several render a page, run the whole pipeline and check that furigana lands on blank paper, including on tilted and angled pages.
- **Interface tests** cover capture to the study and known lists, kanji level and fixed readings, and Live mode. Run Live tests without other heavy work: `testLiveOverlayFollowsPage` depends on timing.

The Simulator has no camera. `SamplePage` stands in for it with a rendered page, and for Live mode a moving one. Live tests can give `LiveReader` a fake `readPage`.

In a Debug build, these launch arguments open a page directly:

| Argument | Effect |
|---|---|
| `-samplePage vertical` or `horizontal` | Opens a rendered page |
| `-selectWord 猫` | Selects a word, by dictionary form |
| `-dense 1` | Tight line spacing |
| `-angled 1` | Page shot at an angle |
| `-inMemory YES` | Keeps real saved words out of it |

The Simulator can't show real speed, focus, heat or translation. Check those on an iPhone.

## Things that are easy to break

- **Don't trust Vision's tracking confidence.** Always check the picture too.
- **Don't write page images anywhere**, including logs, caches and temporary files.
- **`PrivacyCover` must run on `didEnterBackgroundNotification`.** iOS takes its picture as soon as that returns.
- **Keep Live's minimum furigana size at 0.** A minimum makes sizes depend on how close the camera was.
- **Don't add multi-lens cameras** without handling the jump when iOS switches lens.
- **A new system API may need an entry in `PrivacyInfo.xcprivacy`.** It currently lists UserDefaults and file timestamps (MeCab uses `fstat`).
