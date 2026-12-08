#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
app="$root/SignTools Builder.app"
build="$root/.build"
mkdir -p "$build" "$root/dist"
stage=$(mktemp -d "$build/disk-image.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
name="SignTools-Builder-$version-macOS-universal.dmg"
for binary in "$app/Contents/MacOS/SignTools Builder" "$app/Contents/Helpers/builder"; do
    xcrun lipo "$binary" -verify_arch arm64
    xcrun lipo "$binary" -verify_arch x86_64
done

# Keep packaging dependencies out of the system Python and the distributed app.
venv="$build/dmg-tools"
if [[ ! -x "$venv/bin/python" ]]; then python3 -m venv "$venv"; fi
"$venv/bin/python" -m pip --disable-pip-version-check -q install -r packaging/requirements.txt
sips -s format png packaging/Installer.svg --out "$stage/background@2x.png" >/dev/null
sips -z 260 520 "$stage/background@2x.png" --out "$stage/background.png" >/dev/null
"$venv/bin/dmgbuild" -s packaging/dmg-settings.py -D "app=$app" -D "background=$stage/background.png" \
    "SignTools Builder" "$stage/$name"
if [[ -n "${CODE_SIGN_IDENTITY:-}" && "$CODE_SIGN_IDENTITY" != "-" ]]; then
    codesign --sign "$CODE_SIGN_IDENTITY" --timestamp "$stage/$name"
fi
hdiutil verify "$stage/$name" >/dev/null
mv -f "$stage/$name" "$root/dist/$name"
echo "$root/dist/$name"
