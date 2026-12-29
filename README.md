# Novrin Books

An e-book library and reader with highlights. Drop your books on the window, read them, mark what matters, and find it again. Nothing leaves your Mac.

- **Reads** EPUB, PDF, plain text, Markdown and simple HTML.
- **A shelf with covers**, collections, tags, series, and what you are reading, have finished or want to read. A book without a cover gets one.
- **Search** in titles, authors and the whole text of all books at once.
- **A calm page**: turn pages or scroll, one or two columns, eight fonts, size, line spacing, margins, light, sepia or dark. Your place stays exactly where it was, also with larger letters.
- **Contents, footnotes in place, pictures large on a click, links inside the book** and a way back after each jump. Right-to-left and vertical text too.
- **Highlights in five colours, notes and bookmarks**, on one page for all books, and as Markdown or text files.
- **Reading aloud** with the voices of macOS, words looked up in the macOS dictionary, the time left in the chapter.
- **A reading goal, if you like one.** It is off at first. No streaks, no reminders.

## Your books and notes stay yours

- **The files you add are only read.** The app keeps its own copy of each book.
- **Highlights and notes are saved at once.** A safety copy is made on each day of use; the last seven are kept. A damaged or newer library is never overwritten.
- **A highlight never moves to a wrong place.** If its place cannot be found for certain, it is listed with its words instead.
- **Removing a book asks first**, says how many notes go with it, and uses the Trash. The folder in the Trash holds the book and your notes. Drop it on the shelf and everything is back.
- **No internet.** The app has no code that uses it. A web address in a book is shown in full and opened in your browser only after a click and a question.
- **Books are taken apart by a separate, locked part of the app.** It cannot reach your files, the network or other programs. A broken book is named with the reason and stops nothing.

**What you should know**

- **Books with copy protection cannot be opened.** The app says so and leaves the protection alone. Most books bought from Amazon, Apple or Kobo have it.
- Books are shown in the app's own quiet layout, not exactly as the publisher designed them. Fonts from the book, text flowing around pictures, formulas and drawings made of lines are left out. For richly designed books, use a PDF.
- The library is not encrypted by the app. Whoever can use your Mac account can read it in `~/Library/Application Support/Novrin Books`.
- Text you copy, and files you export, are ordinary text that other apps can read.
- A scanned PDF without text can be read, but not searched or marked.

## Keys

| Key | Does |
|---|---|
| → ←, Space, Page Down, Page Up | turn pages; ↑ ↓ scroll |
| Home, End | beginning and end of the book |
| ⌘B | go back after a jump |
| ⌘F | search in the book, or in all books |
| ⌘T, ⇧⌘H | contents; highlights and notes |
| ⌘Y, ⌘D | highlight the selected words; bookmark |
| ⌘L | look up the selected word |
| ⌘R | read aloud, or stop |
| ⌘+ ⌘− ⌘0 | larger, smaller, usual size |
| ⌘Esc | back to the shelf |
| ⌘O | add books |
| ⌘E | export highlights and notes |
| ⌘1 to ⌘3, ⌘, | the pages, settings |

## Limits

- EPUBs that are folders, as Apple Books keeps some of them, are not read, only EPUB files.
- Files up to 500 MB, 64 MB of text in a book, PDFs up to 20,000 pages.
- A highlight lies within one chapter piece, or one page of a PDF.
- When scrolling, a book moves one chapter piece at a time. Vertical text is always in pages.
- It has been tried on one Mac with Apple silicon, with invented books only. It has not been tried with bought or downloaded books, on Intel or on other Macs. The download is for Apple silicon only.

All rules and the measured speed are in [docs/design.md](docs/design.md).

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security. It does not become the standard app for any file.

## Build

- `macos/Sources/BooksCore`: formats, the locked helper, library, search, layout, without the window.
- `macos/Sources/NovrinBooks`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests work only with invented books in temporary folders.

For trying things out, in a debug build only. Without one of the first four a debug build does not start:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps the library there |
| `NOVRIN_DEMO=1` | keeps everything in a temporary folder of its own, with invented books |
| `NOVRIN_SNAPSHOT=<folder>` | draws the window into files and quits; `NOVRIN_SCENES` names the scenes, such as `shelf,page,marks`, `NOVRIN_SIZE` is `1240x780`, `NOVRIN_LOOK` is `light` or `dark` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with invented books through its buttons, menus and keys, kills a second one at work, and ends with code 0 when all was right. `NOVRIN_PARTS` runs some of it |
| `NOVRIN_MEASURE=1` | with `swift test --filter Measure`: speeds with 2,000 books and with 5 MB of text |
