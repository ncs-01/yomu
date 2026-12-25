# Design

What Yomu is for, how it behaves, and why. For how the code does it, see [IMPLEMENTATION.md](IMPLEMENTATION.md).

## Purpose

Yomu is for people who speak Japanese fluently, with a rich vocabulary, but can't read many of the kanji, often because they didn't go to school in Japan. They know the word as soon as they hear it; what stops them is the reading. The range is fluent to native, and the kanji level adjusts within it. It is not a course for learners.

Point the iPhone at a page and the kanji that need it get furigana. It should feel like a reading aid, not a scanner: quick to open, quick to put away, and never in front of the text.

**The test for every feature:** does it get the reader back to the sentence faster? If not, it stays out of the reading screens.

## Principles

1. **The page comes first.** Furigana goes in the blank space beside the print and by default does not cover it. Controls are few and stay at the edges.
2. **Private.** The app has no server, account or analytics. Page pictures live in memory only.
3. **No waiting screens.** The camera shows first; models load behind it. A captured page appears at once and furigana joins it when ready.
4. **Correct over complete.** With no trustworthy reading, show none. When Live mode loses the page, it hides furigana instead of putting it in the wrong place.
5. **Native and small.** Apple frameworks wherever they do the job, and one third-party package for Japanese word splitting.

## How it is used

```mermaid
flowchart LR
    Camera -->|Live on| Live[Live furigana]
    Live -->|Live off| Camera
    Camera -->|shutter| Page[Frozen page]
    Live -->|shutter| Page
    Page -->|tap a word| Card[Word card]
    Card -->|other reading| Fixed[Fixed reading]
    Card -->|opening it adds it| Study[Study list]
    Card -->|check mark| Known[Known words]
    Study -->|check mark| Known
    Page -->|swipe down or ✕| Camera
```

### Camera, Live and the frozen page

| | Live | Frozen page |
|---|---|---|
| For | Glancing at readings | Looking words up |
| Picture | Moving camera view | One full-resolution photo |
| Furigana | Follows the page | Fixed, stays sharp when zoomed |
| Tapping words | No | Yes |

They are separate because a word is hard to tap while the picture moves. The shutter goes from one to the other.

### Kanji level

The reader picks the school grade they can read up to, from none to junior high (2,136 kanji). Words within it get no furigana, in Live mode too. School grades fit better than JLPT levels, which are made for foreign learners.

A word counts as within a grade when all its kanji are, and its reading is made of theirs. 大人 (おとな) and 今日 (きょう) aren't, so they count as junior high.

### One list: study or known

There is no save button. Opening a kanji word adds it to **Study**, with its reading, meaning and the line it was in, or the clauses around it if the line is over 40 characters. It keeps its furigana, even within the kanji level. ✓ moves it to **Known**, where it gets none; another ✓ moves it back. Either list can be cleared.

The list is a log of what was looked up, not a course: nothing is scheduled or tested. Words in kana are never added.

A word means a spelling with one reading, in all its inflections: knowing 角 as かど says nothing about つの.

### The word card

The reading comes first and largest. The meaning is open below it and can be folded away. **日本語** adds one short Japanese definition; the button is missing when there is no trustworthy one.

Other readings sit under the main one. One tap fixes a wrong reading on the whole page, and Yomu learns from it: the fix holds everywhere for a day, so a character's name stays right for the sitting; after that, wherever a neighbouring word is the same; and everywhere once made twice. Ignoring the row costs nothing.

## Decisions

| Decision | Why | Cost |
|---|---|---|
| iOS 26 only | Its document recognition reads vertical Japanese; the older text request found nothing in it | No older iPhones |
| Readings from MeCab and a dictionary, not a language model | Fast, offline, and gives the same answer every time | Rare names and unusual readings can be wrong |
| Clues from the sentence settle common double readings | Apple's on-device language model was tried on 41 such words: it got 24 right at about 250 ms each, no better than MeCab alone. The clues, written with those in view, got all 41, and 29 of 30 new sentences using the same words, at almost no cost | Only the words listed; others rely on MeCab and on corrections |
| A captured page is read twice | Vision shrinks a full page before reading it, so small, dense kanji lose strokes. Reading four lines at a time, in halves when small, cut errors by about half | More processing; furigana, or an open word card, may change a moment after it appears |
| The dictionary settles doubtful kanji | Shapes alone can't tell 主目的 from 主日的. Where the two passes differ, the one that makes words wins, and known look-alikes are tried where text makes no sense | A rare name can be "corrected": 2 of 600 correct sentences were changed |
| Runs of kanji are read whole, then cut into as few words as possible | The tokenizer cuts left to right and can split 主産業 or 今日本屋 wrongly. Sudachi, a newer tokenizer, also defaults to the longest unit | Long compounds show as one word |
| Japanese definitions from Wiktionary, then Japanese WordNet | Free to bundle and short. Only clear matches are used | About 85% of common kanji words have one; 9 MB |
| Dictionary bundled in the app | Lookups are instant and work offline | About 50 MB |
| Furigana limited by the gap between lines, but at least 10 pt where that covers only the edge of the next line | Furigana too small to read is no help | On tight pages it can touch the next line slightly, or be smaller than the size chosen; **Allow overlap** lifts the limit |
| Furigana leans with the print | Square furigana looks crooked on a page shot at an angle | Extra image analysis |
| One camera lens, slightly zoomed | Switching lenses makes the picture jump, and moving in too close blurs the print | Less of the scene in view |
| Live mode draws the camera frame itself | Picture and furigana change together, so they cannot drift apart | The view is slightly behind real time |
| Reading and motion tracking are separate in Live | Reading a page takes many frames, and the hand moves in between | More code, and each match has to be checked |

## Does it use AI?

It uses machine-learning models that run on the iPhone: Apple's text recognition and, if you turn it on, Apple's translation. Word splitting uses MeCab, a statistical model, and definitions come from JMdict, which people write. There is no chatbot, and no text is sent to an AI service.

## Privacy

| Data | Where it goes |
|---|---|
| Photos and Live frames | Memory only; released when the page closes or the frame is replaced |
| Looked-up words, with the lines they were in | On the iPhone, in the app's database |
| Fixed readings, with the words beside them | On the iPhone, in the app's database |
| Settings | On the iPhone |
| Translations | Made on the device, kept in memory until the app quits |

The app makes no network requests of its own. iOS downloads the Japanese translation model from Apple if you agree to it. The database is part of the app's data, so it can be included in your iPhone backup.

iOS keeps a picture of each app for the app switcher, so Yomu covers its screen on the way to the background.

## Known limits

- Handwriting, decorative type and strongly curved pages have not been tested properly.
- Words with several readings can get the wrong one; only about twenty common ones have context clues.
- Rare kanji (甍, 襤褸) are often misread even on a sharp photo.
- The kanji level makes the page quieter, not the processing faster: nearly all the time goes into recognising the print, which has to happen first.
- A blurred photo can be misread, which gives a wrong reading. Retaking it usually fixes that.
- Live mode uses the camera and processor constantly, so the phone warms up. It reads less often when hot.
- System pop-ups may not be hidden in the app switcher picture.
- iPhone only, in portrait.

## Possible next steps

- Capture at 24 or 48 megapixels on phones that can, for very small print. Needs testing for memory and speed.
- Suggest a kanji level from the words looked up.
- Before the App Store: test on several iPhones, and check the credits shown under Vocabulary → ⋯.
