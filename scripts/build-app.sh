#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
build="$root/.build"
mkdir -p "$build"
stage=$(mktemp -d "$build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/SignTools Builder.app"
contents="$app/Contents"
signer="$contents/Resources/Signer"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$signer" "$stage/Builder.iconset"

revision=e22cd19667d2d800821d006c25ab8b77168cb9e1
digest=45edee9f95cec08539e0b9c05e02e6309dfa57869b34e365a8f79393196cb5af
archive="$build/signer-$revision.tar.gz"
verify_archive() {
    [[ -f "$1" && "$(shasum -a 256 < "$1" | cut -d ' ' -f 1)" == "$digest" ]]
}
if ! verify_archive "$archive"; then
    curl -fLsS --retry 3 "https://codeload.github.com/SignTools/SignTools-CI/tar.gz/$revision" -o "$stage/signer.tar.gz"
    verify_archive "$stage/signer.tar.gz" || { echo "Signing files failed checksum verification." >&2; exit 1; }
    mv "$stage/signer.tar.gz" "$archive"
fi
prefix="SignTools-CI-$revision"
tar -xzf "$archive" -C "$signer" --strip-components 1 --exclude '.gitignore' \
    "$prefix/sign.py" "$prefix/insert_dylib" "$prefix/node-utils" \
    "$prefix/libhooker" "$prefix/libsubstitute" "$prefix/libsubstrate"

cp macos/Info.plist "$contents/Info.plist"
minimum=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$contents/Info.plist")
for arch in arm64 x86_64; do
    go_arch=$arch
    if [[ "$arch" == x86_64 ]]; then go_arch=amd64; fi
    CGO_ENABLED=0 GOOS=darwin GOARCH="$go_arch" go build -trimpath -ldflags='-s -w' -o "$stage/builder-$arch" .
    xcrun swiftc -parse-as-library -O -whole-module-optimization -module-name SignToolsBuilder \
        -target "$arch-apple-macosx$minimum" macos/*.swift -o "$stage/gui-$arch"
done
xcrun lipo -create "$stage/builder-arm64" "$stage/builder-x86_64" -output "$contents/Helpers/builder"
xcrun lipo -create "$stage/gui-arm64" "$stage/gui-x86_64" -output "$contents/MacOS/SignTools Builder"

sips -s format png macos/Assets/Builder.svg --out "$stage/master.png" >/dev/null
for layer in Paper Stamp; do
    sips -s format png "macos/Assets/$layer.svg" --out "$contents/Resources/$layer.png" >/dev/null
done
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$stage/master.png" --out "$stage/Builder.iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$stage/master.png" --out "$stage/Builder.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$stage/Builder.iconset" -o "$contents/Resources/Builder.icns"
sign=(--force --sign "${CODE_SIGN_IDENTITY:--}" --options runtime)
if [[ "${CODE_SIGN_IDENTITY:--}" != "-" ]]; then sign+=(--timestamp); fi
codesign "${sign[@]}" --identifier com.mxlted.SignToolsBuilder.insert-dylib "$signer/insert_dylib"
codesign "${sign[@]}" --identifier com.mxlted.SignToolsBuilder.worker "$contents/Helpers/builder"
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"

destination="$root/SignTools Builder.app"
if [[ -e "$destination" ]]; then
    identifier=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist")
    case "$identifier" in
        com.mxlted.SignToolsBuilder|local.signtools.builder) ;;
        *) echo "Another app already uses this destination." >&2; exit 1 ;;
    esac
    # Swap verified bundles on the same volume so an interrupted rebuild leaves a usable app.
    xcrun swift - "$app" "$destination" <<'SWIFT'
import Darwin
if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
    perror("replace app"); exit(1)
}
SWIFT
else
    mv "$app" "$destination"
fi
echo "$destination"
