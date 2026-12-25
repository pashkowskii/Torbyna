# Torbyna

<img src="Torbyna/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="96" alt="Torbyna icon">

**Torbyna** (Ukrainian *торбина*, “a small bag”) is a clipboard history for macOS that lives in the menu bar. It keeps text, code, links, images and references to files, recognizes their type and puts any of them back in one step. The history is encrypted and stays on this Mac: there is no account and no server.

![The panel with the history and the preview of a piece of Swift](docs/images/history.png)

| Editing a formatted text | Hidden passwords |
|---|---|
| ![A formatted text with a list and a table in the editor](docs/images/editor.png) | ![A settings file with blurred values](docs/images/passwords.png) |

## Features

- **History** of texts, images and files with pinned items, tags, saved filters and a calendar.
- **Search** by several words, also in the text of images, PDF, Word and text files. English and Ukrainian.
- **62 languages and file formats** are recognized, with syntax colors in the preview.
- **Formatting is kept.** A copied text is pasted with its styles, links and tables, or as plain text.
- **Editor** in the preview: styles, lists, tasks, tables, links, images, Markdown, find and replace. The original item never changes.
- **Several items** can be chosen and pasted together.
- **Passwords and tokens** are blurred in the list, the preview and on images.
- **Pause, excluded apps and limits** by number and age.
- **Interface** in English and Ukrainian, light and dark, with VoiceOver labels.

## Requirements

- macOS 15.4 or newer
- Xcode 16.3 or newer
- an "Apple Development" certificate (Xcode → Settings → Accounts → Manage Certificates)

The project is signed by the team of its author. To build it with another account, change **Team** of both targets in Xcode → Signing & Capabilities.

## Install and update

```bash
./scripts/install.sh
```

The script builds the app, checks its signature, puts it into `/Applications/Torbyna.app` and starts it. The first build also downloads SQLCipher. Then click the icon in the menu bar and choose **Turn On History**. Nothing is read from the clipboard before that.

To update, run the same command again. The history, the settings and the permissions stay. After the certificate is renewed, macOS may ask for the permissions once more.

The build is signed for development and is not notarized by Apple, so macOS blocks it on other computers.

## Main keys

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

## Privacy and data

| What | Where |
|---|---|
| History | `~/Library/Application Support/Torbyna/` |
| Encryption key | Keychain Access → login → "Torbyna history key" |
| Settings | `~/Library/Preferences/dev.pavlo.Torbyna.plist` |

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
2. Move `/Applications/Torbyna.app` and the folder of the history to the Trash.
3. Remove the encryption key, the settings and the permissions. Without the key a copy of the history can no longer be opened:

```bash
security delete-generic-password -s dev.pavlo.Torbyna.history
defaults delete dev.pavlo.Torbyna
tccutil reset All dev.pavlo.Torbyna
```

## Development

```bash
# Logic: storage, search, type detection, formatted text
swift test --package-path Packages/TorbynaCore

# Interface
xcodebuild -project Torbyna.xcodeproj -scheme Torbyna -destination 'platform=macOS' test
```

Debug builds keep their own history, key and settings, but read the real clipboard, so do not run one next to the installed app. With the argument `-testRun <name>` a debug build has a separate history filled with made-up items and its own pasteboard. Its menu switches between the states of the panel.

- [Architecture](docs/ARCHITECTURE.md) – modules, storage, encryption and the rules of the project
- [Changelog](CHANGELOG.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)
