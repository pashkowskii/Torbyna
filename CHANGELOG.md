# Changelog

All notable changes to this project are documented in this file. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions follow [Semantic Versioning](https://semver.org/).

## [1.2.0] – 2026-12-28

### Added

- ⌘C on a row copies the item, Page Up, Page Down, Home, End, ⌘↑ and ⌘↓ go over the list, and ⌃Return opens the menu of the row.
- ⌘Q quits the app from the open panel, and ⌘H closes the panel.
- Tab over several selected lines of code moves them a level deeper, ⇧Tab moves them back.
- Passwords are also found in cookies, cURL commands, connection strings and keys of Azure, after `-p` in commands and in lists of names and values.
- More commands, YAML files, access logs and traces of JavaScript, .NET and Ruby are recognized.
- The version of the app at the end of "General".

### Changed

- With thousands of items the list opens at once, and a new copy no longer delays the search.
- Large formatted texts open, change and turn into Markdown without delays: bold on 2,000 paragraphs takes half a second instead of 13.
- An item from a password manager keeps its confidential mark when it is pasted or copied again, so other clipboard apps can skip it.
- Enter presses "Try Again" and "Go to History" in the messages that take the whole panel. Turning on the history at the first start still needs a click or Space.
- The question of the first start tells that copied passwords are saved too, blurred and in the encrypted history.
- If the database file was moved away, the images left behind go to a folder "Set Aside 1" and are no longer deleted.
- The icon in the menu bar shows when macOS restricts clipboard access or the history did not open.
- See-through images have a white back in the dark theme.
- JSON with a comma after the last value is a text, because it is not correct JSON.
- More exact Ukrainian texts, with the words of macOS for "Undo" and "Redo".

### Fixed

#### Panel

- Enter, ⌘1–⌘9 and ⌘Delete pressed right after typing act on the found item, not on the one that was selected before. Several quick keys keep their order.
- A second Enter or a double click while an item is still being read no longer pastes it twice.
- An item copied right before the panel opens is in the list and selected.
- Large photos no longer freeze the panel when they are chosen. Esc stops the copying.
- Copied files on a network disk that does not answer no longer stop the list, the search and new copies.
- An empty section, tag or history says what is really there while recording is paused.
- The selected row at the bottom of the list is no longer under the fade.

#### Saving

- A copy that cannot be written no longer holds up the copies after it. It is tried again with every new copy, with "Try Again" and when the app quits.
- Unfinished changes are written before the app quits, also when `install.sh` updates a running app.
- Settings and the editor windows say so in place if a change could not be written.
- A history changed by a newer version, a list that could not be read and a lost image have messages of their own.
- A temporary pause ends also if the clock of the Mac was set back.

#### Privacy

- Passwords with signs such as `(`, `;`, `&` or an escaped quote are hidden whole.
- A found line of a long private key is hidden in the search results, and the hint over a link of a confidential copy no longer shows its address.
- Messages such as "Password: expired" and names of servers are no longer blurred.
- A formatted copy no longer gets links that run something, such as `javascript:`.

#### Types and files

- Sentences about commands, tables and arrows are no longer commands, SQL or code.
- The language named by an editor stays when saved items are detected again.
- Turned pages of scanned PDF files are read as sharp as straight ones.

#### Preview and editor

- A damaged RTF copy or a color out of range no longer ends the app or keeps the preview busy forever.
- "Copy as Markdown" keeps signs that were lost before, such as the last `#` of a heading or `!` before a link.
- Text that a page hides only on paper or on small screens is no longer missing.
- Accented and Greek letters written by name in HTML are shown, and hidden rows of tables are not.
- Pictures in a text are sharp on the whole panel.
- "Replace" goes on when the new word is the same as the old one, and "Find and Replace" no longer finds a part of a joined emoji.
- ⌥⌫ and ⌘⌫ also delete a chosen row or column of a table.

#### Accessibility

- VoiceOver tells when copying or saving failed and that an item is pinned.
- With Increase Contrast the ring of a focused field is stronger.

#### Installation

- If `install.sh` is interrupted, the installed app stays.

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

[1.2.0]: https://github.com/pashkowskii/Torbyna/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/pashkowskii/Torbyna/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/pashkowskii/Torbyna/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/pashkowskii/Torbyna/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/pashkowskii/Torbyna/releases/tag/v1.0.0
