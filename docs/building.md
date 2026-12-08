# Building SignTools Builder

Build on a Mac with Xcode and the Go version specified in `go.mod` or later. Python 3 with `venv` and pip is required to create the disk image. The first build downloads the Go modules and the pinned SignTools-CI archive. The packaging script installs its Python dependencies into a local virtual environment.

```sh
go vet ./...
go test -race ./...
./scripts/build-app.sh
python3 scripts/test-bundle.py
./scripts/package-dmg.sh
```

The build produces `SignTools Builder.app` in the repository root and a versioned disk image in `dist/`. Both the app and the worker include arm64 and x86_64 slices. The default build uses an ad hoc signature for local use.

The application version and minimum system version live in `macos/Info.plist`. Edit `macos/Assets/Builder.svg` to update the window, application, and disk image icons. When updating the signing scripts, change the SignTools-CI revision and archive SHA-256 together in `scripts/build-app.sh`.

## Developer ID distribution

Set `CODE_SIGN_IDENTITY` to a Developer ID Application identity in your keychain. Set `NOTARY_PROFILE` to a keychain profile you configured with `xcrun notarytool store-credentials`. Build from the release commit and submit the app before packaging so the installed app carries its own notarization ticket.

```sh
./scripts/build-app.sh
mkdir -p .build/notarization
ditto -c -k --keepParent 'SignTools Builder.app' .build/notarization/app.zip
xcrun notarytool submit .build/notarization/app.zip --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple 'SignTools Builder.app'
./scripts/package-dmg.sh
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' macos/Info.plist)
dmg="dist/SignTools-Builder-${version}-macOS-universal.dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
(cd dist && shasum -a 256 "${dmg##*/}" > SHA256SUMS.txt)
```

## Standalone worker

```sh
go build -o SignTools-Builder .
./SignTools-Builder -host 127.0.0.1 -port 8090 \
  -key "$BUILDER_KEY" -files "/path/to/SignTools-CI"
```

Set `BUILDER_KEY` to your service’s builder key (at least eight characters) and point `-files` to an extracted SignTools-CI directory containing `sign.py`. For a service on another host, set `-host` to the Mac’s LAN address. Run `./SignTools-Builder -help` to see all options, including the per-job timeout. [Upstream signing files](https://github.com/SignTools/SignTools-CI)
