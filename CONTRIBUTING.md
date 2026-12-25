# Contributing

Thank you for looking here. Reports, ideas, translations and code are all welcome.

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md). Vulnerabilities go through the [private form](SECURITY.md), not through issues.

**Never paste your real clipboard into an issue, a screenshot, a test or a commit.** Replace it with made-up data of the same shape.

## Before you write code

- A small fix can go straight to a pull request.
- For a new feature or a change of behavior open an issue first, so that your work is not lost.
- New dependencies need an agreement in an issue.

## Build

You need macOS 15.4 and Xcode 16.3, or newer. No certificate is needed to build and test:

```bash
swift test --package-path Packages/TorbynaCore
xcodebuild -project Torbyna.xcodeproj -scheme Torbyna -destination 'platform=macOS' test
```

`./scripts/install.sh` installs the app. It signs with your "Apple Development" certificate and saves the team in `Config/Local.xcconfig`, which git ignores. Without such a certificate it makes its own in your login keychain.

A debug build keeps its own history, key and settings, but reads the real clipboard. To work on made-up data, start it with the argument `-testRun <name>`: it then has a separate history and its own pasteboard.

## Rules of the code

[Architecture](docs/ARCHITECTURE.md) explains the parts and the reasons. The most important rules:

- The content of the clipboard never gets into logs, error messages or names of tests.
- Tests use made-up data and named pasteboards, never `NSPasteboard.general`.
- Saved text does not change: spaces, tabs and line breaks stay as they were.
- The app never changes the user's files and never presses Enter.
- A released database migration never changes. Add a new one.
- `Packages/GRDB.swift` and `Torbyna/Highlighting/highlight.js` are copies of other projects and are not edited.
- Code, comments and documents are in English.

## Texts and translations

All texts of the interface live in the String Catalogs. English is the source. A new text needs a Ukrainian translation, with plural forms where there is a number; if you do not speak Ukrainian, say so in the pull request. To add another language, open an issue first.

## Commits and pull requests

- Commits follow [Conventional Commits](https://www.conventionalcommits.org/): `fix(editor): keep the selection after undo`. The subject is an imperative of at most 72 letters, the body says why.
- Branches use the same types: `feat/…`, `fix/…`, `docs/…`.
- One pull request does one thing. It has tests for a changed behavior, a line in `CHANGELOG.md` if users will notice it, and before and after pictures if it changes the interface.
- `main` stays linear, so pull requests are squashed or rebased.
