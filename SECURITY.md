# Security

A clipboard history sees passwords, private messages and work documents, so reports about its safety come first.

## Report a vulnerability

Please do not open a public issue. Use [**Report a vulnerability**](https://github.com/pashkowskii/Torbyna/security/advisories/new) in the Security tab: only the maintainer sees it.

Describe what an attacker can do, how to repeat it, and the versions of Torbyna and macOS. Use made-up data and never attach your own history, its files or the encryption key.

Torbyna is maintained by one person in free time. The aim is to answer within a week. After a fix is released, the report is published with your name, if you want that.

## Supported versions

Only the latest release and `main` get fixes.

## What is protected

- The history is encrypted on the disk: the database and its search index with SQLCipher, images and formats with AES-GCM. The random 256-bit key is in the login keychain and is not synchronized.
- Nothing is sent anywhere. There is no account, no server, no analytics and no crash reporting.
- The internet is used only to download the images that a copied text links to, over `https`, without cookies and never from local addresses. This can be turned off.
- While recording is paused, or in an excluded app, the clipboard is not read.
- Copied text is never run. Copied web pages are read by the app's own reader, which loads nothing. Only RTF, PDF and Word files are read by macOS.

## What is not protected

- **An unlocked Mac.** Anyone who uses it can open the panel. The blur of passwords protects from a look over the shoulder, not from a person at the keyboard.
- **Programs that run as you.** Any of them can read the clipboard itself.
- **Passwords that are not recognized.** If the password manager does not mark them as confidential either, they are saved and shown like other text. Everything copied while recording is on is saved, so exclude your password manager in the settings.
- **The original files.** The history keeps only references to copied files.

A way around the first list is a vulnerability. The second list is known, but ideas about it are welcome as issues.
