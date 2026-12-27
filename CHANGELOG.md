# Changelog

All notable changes of this project are written here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions follow [Semantic Versioning](https://semver.org/).

## [1.1.1] – 2026-12-28

### Search

- A long title with a found word or a blurred part no longer touches the thumbnail beside it.
- Tables keep their lines and fills while a found word or an image is selected in the text.

## [1.1.0] – 2026-12-26

### Text in images

- On a screenshot of a window the cut pieces of the text behind it come after the text of the window, and the title is taken from the window.
- A password in such a window is blurred also when a piece of the text behind it lies between the name and the value.
- Small text is read with fewer mistakes, and quotes and brackets are lost less often. Saved images are read again once in the background.
- A sheet of paper photographed at an angle is made straight and evenly lit before it is read, so small and distant letters are found more often. Screenshots are not changed.
- When two readings of a line differ, the one with real words is taken, by the English and Ukrainian dictionaries of macOS if the Mac has both.
- "№7" in a Ukrainian line is no longer read as "Nº7".
- Several images and files that are read at the same time can no longer stop each other on a Mac with few processor cores.

### Files

- Scanned PDF files are found by their text: up to 50 pages without a text of their own are recognized in each file. Copied files are read again once in the background.

### Installation

- `install.sh` tries again if macOS does not open the app right after an update.

## [1.0.1] – 2026-12-25

### Installation

- `install.sh` works without an "Apple Development" certificate: it makes its own one, once for each Mac. macOS then asks for the access to the encryption key after every update. An Apple certificate is still used if there is one.
- The script checks macOS, Xcode, the free space and the rights before it changes anything, and says what to do. If an update fails, the old version stays.
- A step by step guide for people who have never used Terminal.

## [1.0.0] – 2026-12-25

### History

- Texts, images and references to files are saved from the clipboard, several images of one copy too.
- Search by several words and phrases, also in the text of images, PDF, Word and text files. Found words are marked.
- Pinned items, tags, collections and a calendar. A deleted item can be brought back for 5 seconds.
- Limits by number and age. A lower limit asks before it deletes older items.

### Preview and editor

- 62 languages and file formats are recognized, with syntax colors, indent guides and meaningful titles.
- Formatted text is shown with its headings, lists, tables, links, quotes, code and images.
- A copy of the text can be edited before pasting, also on the whole panel: styles, lists, tasks, tables, links, panels, folding blocks, find and replace.
- Markdown can be turned into a formatted text and back. JSON can be formatted and Base64 decoded.

### Pasting

- Every item returns to the clipboard exactly as it was copied, with its formatting or as plain text.
- Optional automatic paste, and several items pasted together.
- The shortcut ⌃⌘V opens the panel from any app.

### Privacy

- The database, the images and the formats are encrypted. The key is in the login keychain.
- Passwords, tokens and keys are blurred in the list, in the preview and on images.
- Recording can be paused, turned off or skipped for chosen apps.

### Interface

- English and Ukrainian, light and dark, Liquid Glass on macOS 26, VoiceOver labels.

[1.1.1]: https://github.com/pashkowskii/Torbyna/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/pashkowskii/Torbyna/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/pashkowskii/Torbyna/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/pashkowskii/Torbyna/releases/tag/v1.0.0
