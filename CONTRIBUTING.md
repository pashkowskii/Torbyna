# Contributing

Thanks for your interest in Torbyna. Reports, ideas, translations and code are all welcome.

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md). Vulnerabilities go through the [private form](SECURITY.md), not through issues.

**Never paste your real clipboard into an issue, a screenshot, a test or a commit.** Replace it with made-up data of the same shape.

## Before you write code

- A small fix can go straight to a pull request.
- For a new feature or a change of behavior open an issue first, so that your work is not lost.
- Discuss new dependencies in an issue first.

## Build

You need macOS 15.4 and Xcode 16.3, or newer. No certificate is needed to build and test:

```bash
swift test --package-path Packages/TorbynaCore
xcodebuild -project Torbyna.xcodeproj -scheme Torbyna -destination 'platform=macOS' test
```

`./scripts/install.sh` installs the app. It signs with your "Apple Development" certificate and saves the team in `Config/Local.xcconfig`, which git ignores. Without such a certificate it makes its own in your login keychain.

A debug build keeps its own history, key and settings, but reads the real clipboard, so do not run it next to the installed app. To work on made-up data, start it with the argument `-testRun <name>`: it then has a separate history filled with made-up items and its own pasteboard.

## Checks

GitHub runs these for every pull request, together with the tests. All of them must be clean:

- [swift-format](https://github.com/swiftlang/swift-format) decides the layout. It is a part of Xcode; the check uses the one of Swift 6.4, and older versions may lay out a few lines differently.
- [SwiftLint](https://github.com/realm/SwiftLint) looks for usual mistakes and for functions and files that are too long.
- [Periphery](https://github.com/peripheryapp/periphery) looks for code that nothing uses.
- [ShellCheck](https://www.shellcheck.net) reads `scripts/install.sh`. Run it only if you change the script: `brew install shellcheck`, then `shellcheck scripts/install.sh`.
- The warnings of the compiler are errors in the check, not in your own build.

```bash
swift format --in-place --recursive --parallel Torbyna TorbynaTests Packages/TorbynaCore scripts
swiftlint --strict
periphery scan --strict
```

The last two are not a part of Xcode: `brew install swiftlint periphery`. If a finding is wrong, switch the rule off for that line and say why.

GitHub does not always have a free Mac and cancels a check that waits too long. Such checks start again by themselves, up to five times with longer and longer pauses. A check that has failed does not.

## Rules of the code

[Architecture](docs/ARCHITECTURE.md) explains the parts and the reasons, and lists the [rules that every change keeps](docs/ARCHITECTURE.md#invariants). These are the easiest to break:

- Tests use made-up data and named pasteboards, never `NSPasteboard.general`.
- A released database migration never changes. Add a new one.
- `Packages/GRDB.swift` and `Torbyna/Highlighting/highlight.js` are copies of other projects and are not edited.

Code, comments and documents are in English.

## Texts and translations

All texts of the interface live in the String Catalogs. English is the source. A new text needs a Ukrainian translation, with plural forms where there is a number; if you do not speak Ukrainian, say so in the pull request. To add another language, open an issue first.

## Commits and pull requests

- Commits follow [Conventional Commits](https://www.conventionalcommits.org/): `fix(editor): keep the selection after undo`. The subject is an imperative of at most 72 characters, the body says why.
- Branches use the same types: `feat/…`, `fix/…`, `docs/…`.
- One pull request does one thing. It has tests for a changed behavior, a line in `CHANGELOG.md` if users will notice it, and before and after pictures if it changes the interface.
- `main` stays linear, so pull requests are squashed or rebased.
