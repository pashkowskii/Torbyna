# How to install Torbyna

You do not have to know how to program. You install one free app from Apple, copy a few lines into Terminal, and the script does the rest.

Most of the time goes to the download of Xcode, and you do not have to sit next to it.

## What you need

- A Mac with macOS 15.4 or newer. To check it, open the Apple menu in the top left corner of the screen and choose **About This Mac**.
- The password of your Mac, and a user who is an administrator. If the Mac is only yours, you are one.
- The internet and about 20 GB of free space. Almost all of it is for Xcode.

It costs nothing. You do not need a developer account.

## Step 1. Install Xcode

Xcode is the free app of Apple that turns the source code into an app.

1. Open [Xcode in the App Store](https://apps.apple.com/app/xcode/id497799835) and press **Get**, then **Install**. The App Store may ask you to sign in with your usual Apple Account.
2. Wait until the download ends. It is several gigabytes.
3. Open Xcode. Agree to the license and enter the password of your Mac if it asks.
4. If Xcode offers to download additional platforms, such as iOS, you do not need them.
5. When you see the welcome window, quit Xcode. You will not need to open it again.

If the App Store says that Xcode needs a newer macOS, update the Mac first in **System Settings → General → Software Update**.

## Step 2. Install Torbyna

1. Open Terminal: press ⌘Space, type `Terminal` and press Enter. A window for text commands opens.
2. Copy these four lines together, paste them into the window with ⌘V and press Enter:

```bash
cd ~
git clone https://github.com/pashkowskii/Torbyna.git
cd Torbyna
./scripts/install.sh
```

3. Wait. The first time takes several minutes, and for a while nothing new appears. This is normal.
4. macOS may show a window that says that `codesign` wants to use a key in your keychain. Enter the password of your Mac and press **Always Allow**. [Why it asks](#why-macos-asks-for-the-password).
5. At the end you see **Done. Torbyna … is installed and running.** You can close Terminal.

If you see a line that starts with **Error**, it says what to do. More help is in [If something went wrong](#if-something-went-wrong).

## Step 3. Turn on the history

1. Find the icon of Torbyna in the menu bar at the top right of the screen and click it.
2. Press **Turn On History**. Nothing is read from the clipboard before that.
3. If macOS asks whether Torbyna may read the clipboard, allow it. Without it new copies are not saved.
4. Copy any text and click the icon again: the text is in the list.

In the settings of Torbyna you can also turn on **Launch at login**, so that it starts together with the Mac.

## Update

Open Terminal, paste these two lines and press Enter:

```bash
cd ~/Torbyna
git pull && ./scripts/install.sh
```

Your history and settings stay. If macOS asks to let Torbyna use "Torbyna history key", enter the password of your Mac and press **Always Allow**.

Torbyna does not check for new versions itself, because it does not connect to any server for that. To get a message about them, sign in to GitHub, open [the page of Torbyna](https://github.com/pashkowskii/Torbyna) and choose **Watch → Custom → Releases → Apply**. What is new in each version is in the [changelog](../CHANGELOG.md).

## Why macOS asks for the password

Every app on a Mac is signed with a certificate, so that macOS knows it is the same app after an update. Without it you would have to give Torbyna its permissions again each time. The script chooses the certificate:

| | You have an "Apple Development" certificate | You have none, like most people |
|---|---|---|
| The script | Uses it | Makes its own, "Torbyna local signing", once, in the keychain of your Mac |
| First installation | macOS may ask to let `codesign` use the certificate | The same |
| Every update | Nothing more to do | macOS asks to let Torbyna read the key of your history |

- Only a window of macOS asks for the password. The script never asks for it in Terminal and does not see it.
- If you press **Deny**, nothing is lost. The history stays encrypted and does not open until you allow it.
- The certificate of the script works only for this Mac and is not added to the trusted ones.

If you do not want to enter the password at every update, make an "Apple Development" certificate before the first installation. It is free: in Xcode open **Settings → Accounts**, add your Apple Account, then choose **Manage Certificates → + → Apple Development**. If you do it later, macOS asks for the permissions of Torbyna and the access to the key once more.

## If something went wrong

You can always run the script again. If something fails, the version that you had stays, and the script never touches the history.

| What you see | What to do |
|---|---|
| `Xcode is not found` or `Xcode is not ready` | Finish step 1: Xcode must be installed and opened once |
| `Torbyna needs Xcode 16.3 or newer` | Update Xcode in the App Store |
| `Torbyna needs macOS 15.4 or newer` | Update the Mac in **System Settings → General → Software Update** |
| `destination path 'Torbyna' already exists` | You have downloaded it before. Use the two lines from [Update](#update) |
| `No such file or directory` after an update | The folder was moved or deleted. Do step 2 again, the history stays |
| `The build did not work` | Check the internet, open Xcode once and run the script again |
| `Signing did not work` | The window with the password was closed or denied. Run the script again and press **Always Allow** |
| `Your user cannot add apps to /Applications` | Sign in to the Mac as an administrator |
| `macOS did not let Terminal replace the app` | Turn on Terminal in **System Settings → Privacy & Security → App Management** and run the script again |
| `Your Apple certificate is missing or has expired` | Make a new one in Xcode, or delete the file `Config/Local.xcconfig` in the folder of the project |
| No icon in the menu bar | The menu bar may be full: quit another app that has an icon there. ⌃⌘V opens Torbyna too |
| `Encryption key unavailable` in Torbyna | The access to the key was denied. Press **Try Again** and choose **Always Allow** in the window of macOS |
| `macOS restricted clipboard access` in Torbyna | Press **Open System Settings** there and allow the access for Torbyna |

Still does not work? [Open an issue](https://github.com/pashkowskii/Torbyna/issues/new/choose) and copy the last lines from Terminal. Look through them first: they may contain the name of your user.

## Remove

[Remove](../README.md#remove) in the README describes how to delete the app, the history and everything else.
