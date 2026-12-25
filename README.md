# Torbyna

<img src="Torbyna/Assets.xcassets/AppIcon.appiconset/icon_128@1x.png" width="96" alt="Torbyna icon">

**Torbyna** (Ukrainian *торбина*, “a small bag”) is a clipboard history for macOS that lives in the menu bar. It keeps text, code, links, images and references to files, recognizes their type and puts any of them back in one step. Everything stays on this Mac: there is no account and no server. The internet is used only to show the linked images of copied texts, and that can be turned off.

## Install

You need macOS 15.4 or newer, Xcode 16.3 or newer and an "Apple Development" certificate (Xcode → Settings → Accounts → Manage Certificates).

```bash
./scripts/install.sh
```

The script builds the app, checks its signature, puts it into `/Applications/Torbyna.app` and starts it. The first build also downloads SQLCipher.

Then click the icon in the menu bar and choose **Turn On History**. Nothing is read from the clipboard before that.

The build is signed for development and is not notarized by Apple, so macOS blocks it on other computers.

## Use

- A click on the icon opens the panel: sections, the list, the selected item. ↑ and ↓ choose, Enter copies, or pastes if automatic paste is on. Typing searches at once.
- ⌘1–⌘9 take one of the first items, Space widens the preview, ⌘E edits a copy of the text and gives it styles, lists, tasks and links, ⌘J formats JSON and Markdown or decodes Base64, ⇧⌘C copies a formatted text as Markdown, ⌘Z brings a deleted item back.
- Passwords are blurred. The button **Passwords** at the bottom of the preview shows them and hides them again.
- Several items can be chosen with ⇧ and ⌘ and pasted together in this order.
- A text copied with formatting is pasted with it: styles, links, tables. The preview shows it the way it was copied. ⇧Enter pastes only the text, and **Clear Styles** in the editor takes the styles off. Its images are in their places, and a click enlarges them. A click into the words or ⌘E changes them right there; the result keeps its styles and becomes a new item. ⌘V in the text pastes with styles and images, ⌥⇧⌘V without them.
- ⌃⌘F gives a text the whole panel. There Enter makes a new paragraph and ⌘Enter pastes. Leave it to copy something in another app and open the panel again: the text is where it was.
- In a table Tab goes on and adds a row, the small handles select a row or a column and open their menu. **Insert into the Text** in the menu of another item puts it at the cursor. ⌥⌘F finds and replaces.
- ⌃⌘V opens the panel from any app in the middle of the screen, and closes it. The settings change this shortcut or turn it off.
- A right click on the icon pauses recording, opens the settings or quits the app.
- The interface follows the language, the theme and the accessibility settings of the system: "Reduce Transparency", "Increase Contrast", "Reduce Motion". On macOS 26 the panel is glass, on macOS 15 it has solid colors.

## Update

Run the same command again. The history, the settings and the permissions stay.

The certificate is valid for one year. After it is renewed, macOS may ask for the permissions once more.

## Permissions

| Permission | What it is for | Without it |
|---|---|---|
| Clipboard access | Recording new copies. macOS does not always ask for it | New copies are not recorded, the saved history works |
| Accessibility | Automatic paste, off by default. If allowed, the title of the window you copy from also helps to detect the language. The title is not saved | Enter copies, you press ⌘V yourself. The language is detected by the text and by editors made from VS Code |
| Desktop, Documents, Downloads, removable disks | Showing copied pictures, finding files by the text inside them and counting the size of a folder. macOS asks when the first such file is read | These files have an icon instead of a picture and are found by their names only. Such a folder has no size |
| Login items | Launch at login, off by default | You start the app yourself |

All of them can be changed in System Settings.

## Your data

| What | Where |
|---|---|
| History | `~/Library/Application Support/Torbyna/` |
| Encryption key | Keychain Access → login → "Torbyna history key" |
| Settings | `~/Library/Preferences/dev.pavlo.Torbyna.plist` |
| History of debug builds | `~/Library/Application Support/Torbyna Debug/` |

- **The history is encrypted on disk.** The key is in the login keychain under the name "Torbyna history key". If this item is deleted, the history cannot be recovered.
- Anyone who uses your unlocked Mac can still open the panel. A copied password is saved like any other text. It is blurred on the screen, but can be shown and pasted. To avoid that, pause recording or add the password manager under **Don’t record from apps**.
- Text in images is recognized on this Mac, so a password on a screenshot can be found by search. **Find text in images** in settings turns this off and deletes the recognized text. It also covers image files that you copied. Passwords on new images are not blurred then. A new image is read in a few seconds, a very long screenshot takes longer. Until then nothing on it is blurred.
- The text of copied PDF, Word and text files is kept in the encrypted history to find them. **Find text in files** in settings turns this off and deletes that text.
- A text copied from a page often has only links to its images. The app downloads them to show them in the preview and keeps them encrypted with the item. The request has no cookies, but the site sees the address of your network, like when you open the page. **Download images of copied texts** in settings turns this off. Then nothing uses the internet until you press **Show Images**.
- A copied file is only a reference. The app never changes or deletes the file itself.
- Time Machine backups may contain the history.

## Remove the history

To delete items but keep the app, use **Clear History…** in settings. Pinned and tagged items are kept unless you choose to delete them too.

To delete the whole database together with the pinned items and images:

1. Quit Torbyna: right-click the icon and choose **Quit**.
2. In Finder press ⇧⌘G and open `~/Library/Application Support/`.
3. Move the `Torbyna` folder to the Trash.

At the next launch the app starts with an empty history. Never delete single files inside the folder: the database consists of several files that belong together.

## Uninstall

1. Turn off **Launch at login** in settings, then quit the app.
2. Move `/Applications/Torbyna.app` to the Trash.
3. Remove the history as described above.
4. Remove the encryption key, the settings and the permissions:

```bash
security delete-generic-password -s dev.pavlo.Torbyna.history
```

```bash
defaults delete dev.pavlo.Torbyna
```

```bash
tccutil reset All dev.pavlo.Torbyna
```

## Third-party code

- [GRDB.swift](https://github.com/groue/GRDB.swift), MIT license, copied into `Packages/GRDB.swift`.
- [SQLCipher](https://www.zetetic.net/sqlcipher/), copyright ZETETIC LLC, BSD-style license.
- [highlight.js](https://highlightjs.org) 11.13.0, BSD-3-Clause license, unchanged files in `Torbyna/Highlighting/highlight.js`.

## Development

```bash
swift test --package-path Packages/TorbynaCore
```

```bash
xcodebuild -project Torbyna.xcodeproj -scheme Torbyna -destination 'platform=macOS' test
```

Debug builds keep a separate history and separate settings, but they also read the real clipboard. Do not run one next to the installed app.
