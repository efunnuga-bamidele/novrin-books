# Novrin Books for Mac: first version

An e-book library and reader with highlights. For somebody who is not technical: drop a book on the window, read, mark, find it again.

Not in this version: books with copy protection, Kindle and comic formats, syncing, a shop, changing books, fonts that come with a book, embedded sound and video, notes on more than one part of a book at once, Windows, Linux and Android.

## Safety rules

These come before every feature. When a rule and a feature disagree, the feature goes.

1. **What the user made is not lost.** Highlights, notes and bookmarks are written at once and safely, with older copies. A damaged or newer library is never overwritten.
2. **A highlight never moves to a wrong place.** When its place cannot be found for certain, it says so and keeps its words.
3. **The file that was added is only read.** The app keeps a copy of its own and never changes that either.
4. **Books come from strangers.** They are taken apart by a helper that macOS locks in, with limits on size, work, time and memory. One bad book never stops the rest or takes the app down.
5. **No network.** The app has no code that uses it. A web address in a book is shown in full and opened in the browser only after a click and a question.
6. **Copy protection is left alone.** Such a book is named and not opened.
7. **Removing asks**, says how many highlights and notes go, and uses the Trash. The notes go into the Trash with the book and can come back with it.
8. **No pressure.** Reading goals are off at first. No streaks, no reminders, no red numbers.

## What is read

| Kind | How it is known |
|---|---|
| EPUB 2 and 3 | a ZIP file with `META-INF/container.xml` |
| PDF | begins with `%PDF-` |
| HTML | ending `html htm xhtml`, and it is text |
| Markdown | ending `md markdown`, and it is text |
| Plain text | ending `txt text`, and it is text |

The contents decide before the ending does. Other formats are named (Kindle, FictionBook, comics, DjVu, Word, Adobe's `.acsm` ticket and others) and not guessed.

**Copy protection.** EPUB: `META-INF/encryption.xml` names a part that is encrypted by anything but the two known ways of disguising fonts, or a page of the book is in that list, or Apple's `sinf.xml` or a Readium licence is there. PDF: it needs a password. A PDF that opens but forbids copying can be read and marked; its text is not copied and not exported.

**Text encodings**: UTF-8, UTF-16 with a mark, what the file declares, else Windows Latin.

### Limits

| What | Limit |
|---|---|
| File | 500 MB |
| Parts in an EPUB | 20,000 |
| Text of a book, unpacked | 64 MB, and 30 million characters |
| Style sheets | 4 MB and 10,000 rules together; 50 million comparisons, then styles stop |
| Nesting | 200 deep; what is deeper is read as if it were not nested |
| One picture | 64 MB, 100 million dots |
| PDF | 20,000 pages |
| Time and memory of the helper | 120 s for a new book, 30 s for a page or picture, 3 GB |

What really comes out of a ZIP file is counted, not what it says about itself. Names in it are only keys: nothing is ever unpacked to the disk, so no path can lead out.

## How a book is shown, and why

**Own text layout, no web view.** An EPUB is a small web site. Two ways were weighed:

| | Web view | Own layout |
|---|---|---|
| Looks as the publisher meant | nearly | simple books yes, richly designed ones no |
| Scripts, network, files | must be switched off, in several places, for each version of macOS | there is nothing to switch off |
| A place in a book | a path in a page that changes with the parser | a number |
| Pages | tricks with columns, driven by scripts of our own | exact |
| Same for PDF, text, EPUB | no | highlights, search, reading aloud, export are written once |

Safety and exact places are what this app is for, so the layout is our own, with Core Text. The price: no floating boxes, no fonts from the book, tables only as simple columns, no formulas beyond their text, no drawings made of lines inside a page.

A book is turned once into a **reading form**: parts with plain text, and lists that say which stretch is a heading, bold, a link, a picture. It holds no markup, no style sheet and no script. The window only ever sees this form.

Kept from the markup: headings, paragraphs, quotes, lists, preformatted text, simple tables, rules, bold, italic, underlined, struck, raised, lowered, monospaced, small capitals, links, notes, pictures, reading for ruby (in brackets), direction. From style sheets, by tag, class, id and nesting: weight, slant, alignment, indent, margins at the side, hidden, page break before, direction, vertical writing. Everything else is left out.

Vertical text (`writing-mode: vertical-rl`) is laid out in lines from top to bottom and pages from right to left. It is always in pages, not scrolling.

**PDF** pages are drawn by the helper and arrive as bare dots, with the text and the box of each character. They keep their look; font, spacing and margins do not apply. Dark and sepia tint the page.

## The helper

The app starts itself again with `--reader` inside `sandbox-exec`, as Novrin Photos does: no network, no writing, no other programs, no reading of `/Users`, `/Volumes`, `/Applications` or temporary folders. The app hands over the bytes of the book through a pipe. Three jobs: turn a book into its reading form with a small cover; make a picture into dots; draw a page of a PDF. Answers are checked before use: sizes, and every number in every part of the reading form against the length of its text. Pictures and pages arrive as bare dots; the small cover as a JPEG that the helper drew.

A book that ends the helper gets the reason beside its name in the list of what could not be added; the next one gets a new helper. When the helper cannot start, no book gets the blame.

## A place in a book

`(part, position)`: the number of the part and the number of UTF-16 units in its text. It does not depend on font, size, window or columns. Long parts are cut at paragraphs, and long tables between two rows, into pieces of about 60,000 characters, so that layout never has more than that to do; a paragraph over 8,000 characters is cut at a space. In a PDF a part is a page. Each letter's box is asked for with the same number as its place in the text (`selection(for:)`; `characterBounds` skips line ends and shifts), and joined letters such as ﬃ are written out as letters. The form of a PDF is made again with each version of macOS, because its text comes from there.

A highlight keeps: part, start, end, **the words themselves**, 40 characters before and after, and a fingerprint of the text of its part. When a book is opened:

1. Fingerprint equal and the words are there: it is exact.
2. Otherwise (a later version of the app reads the book differently): the words are looked for in the whole book. A place is taken only when what stands around the words fits too, and clearly better than anywhere else. A single place with the same words is not enough. Words with little around them are found again only on the same short page.
3. Otherwise it is listed under "place not found" with its words and note, drawn nowhere, and deleted only by the user.

The place where the user reads is kept in the same way. It changes only when the user moves, not when the look changes: larger and smaller again leads to the same line.

## Where things are kept

`~/Library/Application Support/Novrin Books/`, folders `0700`, files `0600`:

```
library.sqlite     books, places, highlights, notes, bookmarks, collections, tags, reading days, look
Books/<sha-256>/   the copy of each file, under its own name
Safety copies/     of library.sqlite, one for each day of use, the last seven
Cache.noindex/     reading forms, covers, search index; can be made again
```

- SQLite with a log and `synchronous=FULL`. Each step is whole or not there.
- A safety copy is made at the start and the end of the app, and on each further day it stays open, checked before it gets its name.
- Newer version: left as it is, and the app says so. Damaged: nothing is overwritten; the window offers the newest sound copy or an empty library, and keeps the damaged file. Files in `Books` stay, and books that no library knows can be added again.
- Not encrypted by the app. The user's account and FileVault protect it.

**Adding**: the file is read once, its SHA-256 tells whether it is there already. The copy is written under a temporary name, sent to the disk, and gets its name; only then the library has the book.

**Removing**: a folder with the book, its notes as a readable file and as data goes to the Trash. Only then the rows and the copy go. Dropping that folder on the window brings the book back with its notes; what such a folder says is checked like any strange file. Right after removing there is Undo. It uses a copy in the folder `Undo`, because macOS may not let an app read the Trash again. That copy goes with the next removal and when the app starts or ends.

## Search

Titles, authors, series and tags in memory. The text of all books in an index of SQLite (FTS5) with passages of 2,000 characters. All words must be in one passage; the last one may be the beginning of a word; words in quotation marks must stand together. Case, accents, kinds of apostrophes, quotation marks and hyphens, line ends and the points of Hebrew and Arabic do not matter. Languages without spaces are indexed by single characters and compared again in the text.

## Reading aloud, time and goals

The voices are those of macOS, spoken sentence by sentence, with the sentence marked and the page following.

Time left in the chapter: characters to the next entry of the contents, by the pace at which this reader turned pages lately (at first 1,100 characters a minute). Turns under 3 s and over 5 min do not count.

The dictionary is asked with `DCSCopyTextDefinition`, which only looks into the dictionaries on this Mac, and the answer is shown in a card of the app's own. The usual window of macOS was not taken, because it can also ask the web.

Reading days: minutes while the reader is open and in front. One page counts for three minutes at most. A goal in minutes a day can be switched on; the page then shows how much of it is done, and nothing when it is not.

## Parts of the program

| In `BooksCore` | Does |
|---|---|
| `Zip`, `Markup`, `Style`, `Builder` | containers, tags, simple styles, text with marks |
| `Epub`, `Plain`, `Sheets`, `Convert` | the formats |
| `Form` | the reading form and its check |
| `Reader` | the locked helper and its keeper |
| `Library`, `Search`, `Keeper` | what is stored; the index; adding and removing |
| `Anchor`, `Export` | finding places again; Markdown and text |
| `Flow` | layout into lines and pages, rectangles, hits |
| `Samples` | invented books, good and hostile |

The markup reader is our own: one pass, no recursion, no document types, no entities but the fixed list of HTML. So "a billion laughs" and files from outside do not exist for it.

## The window

Four pages: Books, Highlights, Reading, Settings. An open book fills the whole window, with a bar above and below in the colour of the paper. The page is one view of our own that draws the lines, takes mouse and keys, and is read by VoiceOver as text with links. The keys belong to it when a book opens and when a panel, a card or a note is put away.

When scrolling, one part of the book is on the paper at a time, with "Go On" at its end. So the height is always known, and the place cannot drift.

A note is written while it is typed, less than a second after the last key, and at once when the book, the panel or the app closes. When it cannot be written, it stays on the screen and is tried again every three seconds. Leaving the book or the app then asks: try again, copy the note and leave, or stay.

Files opened with the app through Finder are added like dropped ones. The app names no file types, so macOS never makes it the standard app.

## Measured

On an M1 Max, debug build, while other work ran on the Mac, with invented books. `NOVRIN_MEASURE=1 swift test --filter Measure`.

| What | Time |
|---|---|
| Adding 2,000 books, index included | 28 to 31 s, about 15 ms each |
| First picture of the shelf with 2,000 books | 96 ms |
| Jumping about in that shelf | at most 55 ms for a jump |
| Reading it again from the library, with 5,000 highlights | 28 ms |
| Searching the text of all 2,000 books | 3 to 28 ms |
| Memory with 2,000 books | 51 MB |
| Adding a book of 5 MB text | 0.6 s |
| Opening it | 42 ms |
| A jump to its middle, a new size, pages or scrolling | 13 to 15 ms |
| Searching it for a common word | 40 ms |
| The same without chapters, a jump to the middle | 47 ms |

## Later

Fonts from the book, floating pictures, hyphenation, ruby above the line, formulas, notes across parts, comics, syncing between devices, other systems.
