#!/bin/bash
# Builds Torbyna and installs or updates it in /Applications.
# The history and the settings are never touched.
set -euo pipefail
cd "$(dirname "$0")/.."

app="/Applications/Torbyna.app"
staged="/Applications/.Torbyna.new.app"
bundle_id="io.github.pashkowskii.Torbyna"
built="build/Build/Products/Release/Torbyna.app"

fail() { echo "Error: $1" >&2; exit 1; }
identifier() { /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Contents/Info.plist"; }

if [ -e "$app" ] && [ "$(identifier "$app")" != "$bundle_id" ]; then
  fail "$app is a different app. Nothing was changed."
fi

# macOS ties the permissions to the certificate, so the app needs a stable one. A free Apple Account has it.
if [ ! -e Config/Local.xcconfig ]; then
  team="$({ security find-certificate -c "Apple Development" -p || true; } 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')"
  [ -n "$team" ] || fail "There is no \"Apple Development\" certificate. Make one in Xcode → Settings → Accounts → Manage Certificates and run this again."
  printf 'CODE_SIGN_IDENTITY = Apple Development\nDEVELOPMENT_TEAM = %s\n' "$team" > Config/Local.xcconfig
  echo "The team $team is saved in Config/Local.xcconfig."
fi

echo "Building…"
xcodebuild -project Torbyna.xcodeproj -scheme Torbyna -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build -quiet build

codesign --verify --deep --strict "$built" || fail "The signature is not valid. Nothing was changed."
# Permissions are tied to the certificate, so an ad-hoc signature would lose them.
signature="$(codesign -dvv "$built" 2>&1)"
[[ "$signature" == *"Authority=Apple Development"* ]] || fail "The build is not signed with the Apple Development certificate. Nothing was changed."

echo "Installing…"
rm -rf "$staged"
# Moved, not copied: macOS must not find a second app with the same identifier.
mv "$built" "$staged"
executable="$app/Contents/MacOS/Torbyna"
if pkill -f "^$executable"; then
  for _ in $(seq 50); do pgrep -f "^$executable" >/dev/null || break; sleep 0.1; done
  if pgrep -f "^$executable" >/dev/null; then fail "Torbyna is still running. Quit it and try again."; fi
fi
rm -rf "$app"
mv "$staged" "$app"
open "$app"
echo "Torbyna $(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist") is installed and running."
