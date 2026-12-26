<p align="center"><img src="docs/icon.png" width="160" alt="HOLE ERTH icon: a globe in black pixels with the letters E, R, T and H around it"></p>

# HOLE ERTH

A toolbox for making things out of words and old pictures. A native Mac app, version 3.0.

You write until a word sticks, look for it on 1990s clip art discs and in old magazines on archive.org, and lay what you find on paper. Then it goes to Pixelmator Pro, every picture and slogan on its own layer.

The app was first called ClipDisc. See [Names](#names) for where that word is still used on purpose.

## The three places

**KEPT** runs along the bottom of all three. It holds the words and pictures you kept.

### THINK

![THINK: eleven brainstorming sheets, three of them ready](docs/think.png)

Brainstorming sheets with a time limit. You can fill in NOUNS, COLLISION and CUT-UP. The other eight are shown in grey, because they are only on paper for now. Circle a word and it goes to KEPT. The app never fills in a sheet for you.

### FIND

![FIND: pictures on a wall, with a card about what is open on the right](docs/find.png)

- Write a word, or paste an archive.org link. A link waits until you click OPEN IT or press Return.
- Tick the piles to look in: ZINES, MAGAZINES, COMICS, CLIP ART, FRINGE, CATALOGUES, ODD BOOKS, or a pile of your own.
- WHOLE ISSUES finds whole discs, zines and magazines instead of single pictures.
- Inside a disc, the card on the right shows the disc, or the picture you clicked.
- LOOKS LIKE and OPPOSITE OF search with a picture instead of a word. OPPOSITE OF needs the search by meaning.
- IMPORT YOUR OWN takes a disc, a folder, a disc image, a ZIP, a PDF or picture files. You can also drop them on the window.

It reads GIF, PCX, BMP, ICO, JPEG, PNG, TIFF, TGA, FLI, FLC, WMF, EPS, PDF, PSD, SVG, WEBP and HEIC, and on this Mac whatever else macOS can open.

### PAGE

![PAGE: a rabbit and two slogans on a sheet of paper](docs/page.png)

Paper from A6 to A1. Drag pictures from KEPT, from FIND or from Finder, write slogans, pick a font. SEND TO PIXELMATOR opens it at 300 dpi and keeps a copy in Pictures › HOLE ERTH. EXPORT makes a PDF, PNG, SVG or layered PSD, so Pixelmator Pro is not required.

## Build it

You need macOS 14 or newer and Swift 5.9 or newer (Xcode or its command line tools). There are no other packages to install.

```bash
./build.sh
```

This makes `HOLE ERTH.app` next to the script. It is signed for the Mac it was built on, not notarised for giving to others.

## What it saves, and what it sends

| What | Where |
|---|---|
| Sheets, kept words and pictures, pages, piles, what it learned about each disc | `~/Library/Application Support/ClipDisc` |
| Pictures fetched from archive.org, thumbnails | `~/Library/Caches/ClipDisc` |
| Settings | the `local.clipdisc.browser` preferences |
| Pages sent to Pixelmator | `~/Pictures/HOLE ERTH` |

- The app only reads the discs and files you open.
- There is no account and no tracking. It talks to archive.org for searches and pictures.
- Search by meaning is optional. If you say yes, it downloads Apple's MobileCLIP-S2 model from Hugging Face and Apple's GitHub page. The model then runs on the Mac.
- It asks for permission to control Pixelmator Pro the first time you send a page.

## Names

HOLE ERTH is the name of the app. In code, where a space can't go, it is `HoleErth`.

The first name, ClipDisc, stays in the bundle identifier, the data and cache folders, the page file type (`.clipcomp`, `local.clipdisc.composition`) and the keys of cached cut-outs. Changing them would leave everything a person has saved behind.

## Find your way in the code

Everything is in `Sources/HoleErth`. It is one SwiftUI target.

| Part | Files |
|---|---|
| App, menus, the three places, KEPT | `App`, `Shell`, `Kept`, `Style`, `Viewer` |
| THINK | `Sheets` |
| FIND | `FindView`, `DiscCard`, `Covers`, `PileViews`, `Preview`, `Views` |
| Searching piles and scanned pages | `Digger`, `Scans`, `PictureFinder` |
| The open disc, folder or files | `Library`, `LibraryModel`, `Catalog`, `ZipArchive` |
| archive.org, and reading inside disc images without downloading them | `ArchiveOrg`, `ArchiveSearch`, `DiscImage` |
| Reading old picture formats | `Decoders`, `Vector` (WMF), `Illustrator` (EPS), `Imaging` |
| Search by meaning, and what a picture shows | `Meaning`, `MeaningIndex`, `Analyzer`, `AssetStore` |
| PAGE and fonts | `PageView`, `StudioViews`, `Composition`, `FontBook`, `FontList` |
| Cut-outs, export and Pixelmator Pro | `Prep`, `Ship` |
| Tests | the files ending in `Test` |

`Support` holds the icon and `Info.plist`. `docs` holds the pictures on this page.

## Test it

```bash
./test.sh "/path/to/a folder of pictures"
```

The tests are part of the app and run with real clicks and keys in windows placed off screen. They save in a scratch folder. The script says what the folder needs. Keep your hands off the mouse and keyboard while they run, and don't run several at once: a busy Mac can miss a click.

Not in the script: the menus (`--menu-test`, which starts the full app) and sending to Pixelmator Pro (`--pixelmator-test`).

## Known limits

- Eight of the eleven sheets can't be filled in yet.
- Cut-outs sometimes leave a piece of the background behind.
- Packed discs on archive.org show only their cover until you save them on the Mac.
- Books that archive.org only lends are hidden.
- Of the ZIP files inside a disc on archive.org, the app opens up to 800, and none over 3 MB. Save the disc on the Mac to see the rest.
- CorelDRAW files, and ZIP files inside other ZIP files, are not read.
- The tests imitate a drag from Finder. They don't do a real one.
