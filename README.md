<div align="center">

<img src="Torbyna/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="112" alt="Torbyna icon">

# Torbyna

**An encrypted clipboard history for macOS that finds text even inside your screenshots**

[![CI](https://github.com/pashkowskii/Torbyna/actions/workflows/ci.yml/badge.svg)](https://github.com/pashkowskii/Torbyna/actions/workflows/ci.yml)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 15.4 or newer](https://img.shields.io/badge/macOS-15.4%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)

[Install](#install-and-update) · [Keys](#main-keys) · [Compare](#other-clipboard-managers) · [Questions](#questions) · [Privacy](#privacy-and-data) · [Contribute](CONTRIBUTING.md)

</div>

<img src="docs/images/demo.webp" width="100%" alt="A tour of Torbyna: pasting into another app, search inside images and files, code in colors, the light and the dark look, the editor, tags, the calendar, blurred passwords and settings">

macOS remembers one copy. Torbyna (Ukrainian *торбина*, “a small bag”) keeps them all: text, code, links, images and references to files. It lives in the menu bar, recognizes what you copied, finds it by a word, even inside a picture, and puts it back in one step. The history is encrypted and stays on this Mac: there is no account, no server and no analytics.

| Editing a formatted text | Hidden passwords |
|---|---|
| ![A formatted text with a list and a table in the editor](docs/images/editor.png) | ![A settings file with blurred values](docs/images/passwords.png) |

## Features

- **History** of texts, images and files with pinned items, tags, saved filters and a calendar.
- **Search** by several words, also in the text of images and photos, PDF with scans, Word and text files. English and Ukrainian.
- **62 languages and file formats** are recognized, with syntax colors in the preview.
- **Formatting is kept.** A copied text is pasted with its styles, links and tables, or as plain text.
- **Editor** in the preview: styles, lists, tasks, tables, links, images, Markdown, find and replace. The original item never changes.
- **Several items** can be chosen and pasted together.
- **Passwords and tokens** are blurred in the list, the preview and on images.
- **Pause, excluded apps and limits** by number and age.
- **Interface** in English and Ukrainian, light and dark, with VoiceOver labels.

## Install and update

There is no ready-made download yet: an app that Apple has not notarized is blocked on other computers, and notarization needs a paid account. So you build Torbyna yourself, with one command.

**New to Terminal? Follow the [step by step guide](docs/INSTALL.md).** It explains every step, every window and what to do if something goes wrong.

In short:

1. Have macOS 15.4 and [Xcode](https://apps.apple.com/app/xcode/id497799835) 16.3, or newer. Open Xcode once after its installation. You do not need a developer account.
2. Run in Terminal:

```bash
git clone https://github.com/pashkowskii/Torbyna.git
cd Torbyna
./scripts/install.sh
```

3. If macOS asks for the password of the keychain, enter the password of your Mac and choose **Always Allow**.
4. Click the icon in the menu bar and choose **Turn On History**. Nothing is read from the clipboard before that.

The script checks that everything needed is there, builds and signs the app, and puts it into `/Applications/Torbyna.app`. It uses your "Apple Development" certificate if you have one, otherwise it makes its own in your login keychain. [What is the difference](docs/INSTALL.md#why-macos-asks-for-the-password).

To update, run `git pull` and the script again. The history and the settings stay.

## Main keys

![The panel with the history and the preview of a piece of Swift](docs/images/history.png)

⌃⌘V opens and closes the panel from any app. It can be changed or turned off in settings. The other keys work only while the panel is open.

| Keys | Action |
|---|---|
| Typing, ⌘F | Search |
| ↑ ↓, with ⇧ | Choose an item, choose several |
| Enter | Copy, or paste if automatic paste is on. ⇧Enter does it without formatting |
| ⌘1–⌘9 | Take one of the first items |
| ⌘E, ⌃⌘F | Edit a copy of the text, edit it on the whole panel |
| ⌘K, ⌥⌘F | Add a link, find and replace while editing |
| ⌘J | Format JSON or Markdown, decode Base64 |
| ⇧⌘C | Copy the text of an image, or a formatted text as Markdown |
| ⌘P, ⌘T, ⌘Delete | Pin, tag, delete |
| ⌘Z | Bring back an item deleted in the last 5 seconds |
| ⌘D, `⌘,` | Calendar, settings |
| Space | Collapse the sidebar |

A right click on the icon pauses recording, opens the settings or quits the app.

## Permissions

All of them can be changed in System Settings.

| Permission | What it is for | Without it |
|---|---|---|
| Clipboard access | Recording new copies. macOS does not always ask for it | New copies are not recorded, the saved history works |
| Accessibility | Automatic paste, off by default. If allowed, the title of the window you copy from also helps to detect the language. The title is not saved | Enter copies, you press ⌘V yourself |
| Desktop, Documents, Downloads, removable disks | Showing copied pictures, finding files by their text, counting the size of a folder | Such files have an icon instead of a picture and are found only by name |
| Login items | Launch at login, off by default | You start the app yourself |

## Other clipboard managers

[Maccy](https://github.com/p0deje/Maccy) and [Clipy](https://github.com/Clipy/Clipy) are free and open too. They are older, have many more users and are easier to install. This is how they differ, by their sources in December 2026:

| | Torbyna | Maccy | Clipy |
|---|---|---|---|
| Looks like | A panel with a list and a preview | A small list | A menu |
| Install | Build it yourself | Download, Homebrew | Download |
| macOS | 15.4 | 14 | 14 |
| The app encrypts its history | Yes | No | No |
| Text in images is found | Yes | Yes | Yes |
| Text in PDF, Word and text files is found | Yes | No | No |
| Copies that a password manager marks as confidential | Saved and blurred, or not read if you exclude the app | Skipped | Skipped, can be changed |
| Snippets | No, but items can be pinned and tagged | No, but items can be pinned | Yes |
| Interface languages | 2 | More than 40 | 10 |

macOS 26 has its own clipboard history in Spotlight, which keeps copies for up to 7 days. If that is enough, you need no other app. Choose Maccy if you want something small and proven, and Torbyna if you copy a lot of code, documents and pictures and want them encrypted.

## Questions

**Does it save my passwords?** Yes, like everything else that is copied while recording is on. They are encrypted on the disk and blurred on the screen if they are recognized or marked by the password manager. Better add your password manager under **Don’t record from apps** in settings.

**Does it send anything?** No. The only requests download the images that a copied text links to, and one setting turns them off. [All of that code](Packages/TorbynaCore/Sources/TorbynaCore/PictureDownloader.swift) is in one file.

**Why does Enter only copy?** Automatic paste is off at first, because macOS needs the Accessibility permission for it. Turn it on in settings. In terminals the app always only copies, because a pasted text of several lines may run commands.

**Can I sync the history between Macs?** No. The key stays in the keychain of this Mac and is not synchronized, and no server is planned.

**The shortcut ⌃⌘V does nothing.** Another app may use it. Choose another one in settings.

**Can I trust it?** You build it from the sources you can read. [Security](SECURITY.md) says what is protected and what is not.

## Privacy and data

| What | Where |
|---|---|
| History | `~/Library/Application Support/Torbyna/` |
| Encryption key | Keychain Access → login → "Torbyna history key" |
| Certificate, if the script made one | Keychain Access → login → "Torbyna local signing" |
| Settings | `~/Library/Preferences/io.github.pashkowskii.Torbyna.plist` |

- **The key is the only way to read the history.** If the keychain item is deleted, the history cannot be recovered.
- **The blur is not a lock.** Anyone who uses your unlocked Mac can open the panel, show a password and paste it. To keep passwords out of the history, pause recording or add the password manager under **Don’t record from apps**.
- **Images are checked after they are saved.** Until the text of a new image is read, nothing on it is blurred, and a password that is not recognized stays visible. If **Find text in images** is off, passwords on new images are not blurred.
- **The internet is used for one thing:** to download the images that a copied text only links to. The request has no cookies, but the site sees the address of your network. **Download images of copied texts** in settings turns this off. Then nothing is downloaded until you press **Show Images**.
- The text of copied images and files is kept in the encrypted history for the search. Two settings turn this off and delete that text.
- A copied file is only a reference. The app never changes or deletes the file itself.
- Time Machine backups may contain the history.

## Remove

**Clear History…** in settings deletes the items and keeps the app. Pinned and tagged items stay unless you choose to delete them too.

To delete the whole history, quit the app and move the folder `~/Library/Application Support/Torbyna` to the Trash. Never delete single files inside it: the database consists of several files that belong together.

To uninstall the app:

1. Turn off **Launch at login** in settings, then quit the app with a right click on its icon.
2. Move `/Applications/Torbyna.app`, the folder of the history and the folder with the source code to the Trash. The files of the build are in `~/Library/Caches/io.github.pashkowskii.Torbyna.build`, delete them too.
3. Remove the encryption key, the settings and the permissions. Without the key a copy of the history can no longer be opened:

```bash
security delete-generic-password -s io.github.pashkowskii.Torbyna.history
defaults delete io.github.pashkowskii.Torbyna
tccutil reset All io.github.pashkowskii.Torbyna
```

4. If the script made a certificate, delete it together with its private key:

```bash
security delete-identity -c "Torbyna local signing"
```

## Development

```bash
# Logic: storage, search, type detection, formatted text
swift test --package-path Packages/TorbynaCore

# Interface
xcodebuild -project Torbyna.xcodeproj -scheme Torbyna -destination 'platform=macOS' test
```

No certificate is needed for this. Debug builds keep their own history, key and settings, but read the real clipboard, so do not run one next to the installed app. With the argument `-testRun <name>` a debug build has a separate history filled with made-up items and its own pasteboard.

Reports, ideas and translations help as much as code. If Torbyna is useful to you, a star helps other people find it.

- [Installation](docs/INSTALL.md) – step by step, with the possible problems
- [Contributing](CONTRIBUTING.md) – how to report, build and send a change
- [Architecture](docs/ARCHITECTURE.md) – modules, storage, encryption and the rules of the project
- [Changelog](CHANGELOG.md)

## License

[MIT](LICENSE). Torbyna uses GRDB.swift, SQLCipher and highlight.js under [their own licenses](THIRD_PARTY_NOTICES.md).
