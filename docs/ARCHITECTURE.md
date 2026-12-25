# Architecture

Torbyna is a native menu bar app: SwiftUI for the interface, AppKit for the menu bar, the panel, the text views and the pasteboard, SQLite through GRDB for the history. It has no Dock icon and no server.

- [Modules](#modules)
- [The path of one item](#the-path-of-one-item)
- [Returning an item](#returning-an-item)
- [Storage](#storage)
- [Search](#search)
- [Encryption](#encryption)
- [Formatted text](#formatted-text)
- [Network](#network)
- [Short processes](#short-processes)
- [Rules that must not be broken](#rules-that-must-not-be-broken)
- [Reasons for the main decisions](#reasons-for-the-main-decisions)

## Modules

| Folder | What it does |
|---|---|
| `Packages/TorbynaCore` | All logic without an interface: type detection, recording rules, database, encryption, search, reading of text in images and files, formatted text |
| `Torbyna/Pasteboard` | Watches the pasteboard, reads copies and writes items back |
| `Torbyna/Pasting` | Returns the focus and optionally presses ⌘V |
| `Torbyna/MenuBar` | The icon, its menu, the hint after copying, the debug menu |
| `Torbyna/Panel` | The two windows of the panel, its state in `PanelModel`, the keys in `PanelKeyMap` |
| `Torbyna/Screens` | SwiftUI views and the text views of the preview and the editor |
| `Torbyna/Design` | Colors, icons and labels of types, the blur |
| `Torbyna/Highlighting` | Syntax colors with highlight.js; `languages.js` has our own rules |
| `Torbyna/Support` | Settings, language, the global shortcut, background reading of texts and pictures, data for debug builds |
| `Packages/GRDB.swift` | GRDB built with SQLCipher, sources unchanged |
| `Config` | Signing. `Local.xcconfig` with your own team is not in git |

`AppController` puts the parts together. The interface reaches the history only through the `ClipRepository` protocol. GRDB types and file paths do not leave `TorbynaCore`.

`Torbyna/` and `TorbynaTests/` are synchronized with the Xcode project, so a new file in them needs no change of `project.pbxproj`.

## The path of one item

```text
change of the pasteboard → recording state, exclusions, permission of macOS
                         → files, text or images
                         → type and language → hash → check for a duplicate
                         → one transaction: the item and the search index
                         → the list is updated, the selection stays
```

- `ClipboardMonitor` compares the change counter every 0.2 s. At launch, after a pause and after our own writing it only remembers the counter and does not read the content.
- `accessBehavior` is checked before reading. After a refusal the app does not read in a loop and explains where to allow access.
- Some apps clear the pasteboard first and write a little later. If it is empty after a change, the monitor looks at it for 3 s more.
- Files come before text, because Finder also writes their names as text. Text comes before an image, because spreadsheets add a picture of the same cells.
- The text is saved at once. Its original formats are read after it and may take a slow app up to 10 s.
- An exact repeat updates the time and the source of the existing item. The comparison is by bytes, so other spaces or another case make another item.
- The text of images and files is recognized later in the background, one at a time, and added to the search. Late results for a deleted item are dropped.
- Reading runs on `ReadingThreads`, not on the threads that all Swift tasks share: Vision needs one of those itself while the caller waits, so several readings at once would stop each other forever.
- An image is read whole and in enlarged parts. `KnownWords` chooses between two readings of a line by the dictionaries of macOS, on this Mac. If one of them is missing or does not answer, the confidence of Vision decides alone. `PhotoSheet` makes a photographed sheet straight and brings the places of passwords back to the photo.
- Pages of a PDF without a text are recognized like images, at most 50 in a file.

`ClipClassifier` detects the type by the content. The language that the source editor writes to the pasteboard and the title of its window only help with an unclear text. The text is never run. A type chosen by the user is never replaced.

## Returning an item

1. The active app and its window are remembered before the panel opens.
2. The exact text with its formats, the original images or the files are written to the pasteboard. If this fails, the panel stays open.
3. The panel closes and the previous app gets the focus.
4. With automatic paste on, `PasteController` waits up to 1 s and presses ⌘V only if all of this is true: the permission is granted, the same app and window are active, the panel no longer has the keyboard, no ⇧, ⌥ or ⌃ is held, and the chosen item is still on the pasteboard. Otherwise the item waits for ⌘V of the user, and a hint says so.

Terminals only get a copy, because a pasted text of several lines may run commands. Enter is never pressed. The hint is a separate non-activating `NSPanel`, so it does not take the focus.

## Storage

```text
~/Library/Application Support/Torbyna/
    Database/clipboard.sqlite
    Storage/Originals/<first two characters>/<name>
```

| Table | Content |
|---|---|
| `clipboard_items` | Text, title, type, source, times, pin, hash, text for the search |
| `clipboard_copies` | The time of every copy, for the calendar |
| `attachments`, `item_attachments` | Originals of images. One original may belong to several items |
| `item_files` | Path, name and bookmark of a copied file |
| `item_formats` | The original formats of a text |
| `item_pictures` | Pictures of a formatted text |
| `item_drafts` | Unfinished changes of the editor |
| `content_analysis`, `file_texts` | Recognized text and the places of passwords. Derived data that can be made again |
| `tags`, `clipboard_item_tags`, `collections` | Tags and saved filters |
| `clipboard_search` | FTS5 index, kept up to date by triggers |

- `DatabaseManager` opens one `DatabasePool` in WAL mode with foreign keys and applies `Migrations`. A database made by a newer version of the app is not opened.
- A released migration never changes. A new structure is a new migration.
- Detection, titles and recognition have versions. After a change of their rules the saved items are processed again in the background.
- The limits by number and age apply after a new copy, at launch and when the user confirms a lower limit. They skip pinned and tagged items and items with unfinished changes.
- A deleted item waits 5 s for an undo and only then leaves the database. An original is removed with its last item.

## Search

- `searchText` holds the text, the names of files and of the source app in lowercase, made in Swift. `LIKE` and `lower()` of SQLite change the case of Latin letters only.
- The index uses the `trigram` tokenizer. It does not find words shorter than 3 characters, so these are searched with `instr`.
- All words of a query have to be found, in any order. Quotation marks keep a phrase whole.
- The list is loaded in pages of 50 rows. The rows have no full text.

## Encryption

- SQLCipher encrypts the whole database with the index and the log. Originals, formats and downloaded pictures are sealed one by one with AES-GCM.
- One random 256-bit key is in the login keychain and is not synchronized. The keys for the database and for the files are derived from it.
- A new key is made only if there is no encrypted history. If the key cannot be read, nothing changes and the panel says so. There is no spare key.
- A plain database is copied into an encrypted file, compared row by row and only then replaced.
- The files of formats have random names, because the hash of a short text could be guessed.
- Not protected: the unlocked Mac and the copied files themselves.

Passwords are saved like any other text. `SecretFinder` finds them when an item is shown, and the screen gets blurred made-up letters instead of the real ones. On images their places are found together with the text, after `ImageTextOrder` has put aside the cut pieces of a text behind a window.

## Formatted text

- `HTMLReader` and `RTFReader` turn the copied formats into `FormattedText`: paragraphs, tables, styles and pictures. HTML has a reader of its own, because the one of the system could load content from the network. RTF cannot do that and is read by the system.
- A text over 60,000 letters, 3,000 paragraphs, 1,000 cells or 40 columns is shown as plain text, so that the panel does not stop. Its formats are still pasted.
- Without changes the formats return byte for byte.
- After a change `EditedCopy` writes only the changed paragraph or cell into the original HTML and reads the result again to compare. If the place is not certain, a larger part is written anew. RTF is kept only if the same change can be made in it.
- The result of editing is a new item. The original never changes.

## Network

`PictureDownloader` is the only code that uses the internet. It downloads the pictures that a copied text only links to.

- Only `https`, without cookies, credentials, the address of the page or the name of the app.
- Never to addresses of this Mac or of the local network, also after a redirect.
- At most 100 pictures and 100 MB for a text, 4 at a time. They are encrypted and deleted with their item.
- With the setting off, only after the user presses "Show Images". The pictures of a confidential item always need this button.

## Short processes

The app starts itself with an argument for two tasks that cannot be stopped from inside:

| Argument | Task | Why |
|---|---|---|
| `--read-formats` | `FormatReader` asks the source app for the formats of a copy | A slow app would stop the panel, and `NSPasteboard` cannot be used from two threads |
| `--highlight-syntax` | `SyntaxHighlighter` runs highlight.js | Rare texts keep its regular expressions busy for minutes |

The data goes through pipes and never touches the disk.

## Rules that must not be broken

- The content of the clipboard never gets into logs, error messages, names of tests or commits. Tests use made-up data only.
- Tests never touch `NSPasteboard.general`, only named pasteboards.
- While recording is paused or an excluded app is active, the content is not read.
- Everything else that is copied is saved, without filters for secrets and without size limits.
- The saved text does not change: spaces, line breaks and tabs stay.
- The files of the user are never changed or deleted.
- The database is never deleted or made again because of an error.
- A new key is never made while an encrypted history exists. The key never gets into files, logs or tests.
- Enter is never simulated. ⌘V is pressed only under the conditions above.
- Outside its panel the app takes only the one shortcut that opens it.
- The sources of GRDB and highlight.js are not edited.
- English is the source language of the String Catalog. Every new text gets a Ukrainian translation, with plural forms where there is a number.

## Reasons for the main decisions

| Decision | Reason |
|---|---|
| macOS 15.4 as the minimum | `NSPasteboard.accessBehavior` is available from it |
| GRDB copied into the repository | It supports SQLCipher with Swift Package Manager only through a changed `Package.swift` |
| App Sandbox is off | The app is distributed outside the App Store |
| A stable certificate and a fixed bundle identifier | macOS ties the permissions to them. An ad-hoc signature would lose the permissions after every build |
| `install.sh` makes a certificate if there is no Apple one | The app can be installed without an account in Xcode. Such a certificate has no team. So macOS asks for the access to the encryption key after every update, and the app is allowed to load the SQLCipher library inside it without the check of the team |
| A click selects, Enter copies | Copying by one click would replace the clipboard by accident |
| The panel from the keyboard does not activate the app | The cursor of the previous app stays in its place, also in full screen |
| Everything is saved and passwords are only blurred | A skipped copy is a lost copy. Exclusions and the pause are the way to keep something out |
| Files are references | The history does not duplicate the disk and never owns the files of the user |
