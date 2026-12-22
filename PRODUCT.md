# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

This is a macOS-only app. `ios` is the closest value Impeccable supports and loads its Apple-native guidance. Where iPhone and Mac conventions differ, follow the Mac: windows, the menu bar, the Dock, pointer and keyboard. There is no iPhone or iPad version.

## Users

Self-hosters who already run their own SignTools web service and want a Mac to sign apps for their devices. They are comfortable with YAML, IP addresses and a home network, but are not necessarily Mac or iOS developers.

They give the app close attention during setup and when something fails. The rest of the time it runs in the background on a Mac that may be dedicated to signing or shared with everyday use.

## Product Purpose

SignTools Builder runs a SignTools signing worker on a Mac. It accepts jobs from the user's SignTools web service, runs the signing scripts and returns the results.

Success means the user connects it once, then jobs keep getting signed without them having to think about the builder.

## Positioning

Set up, then forget. The upstream self-hosted builder is a command-line program. This fork wraps the same Go worker in a native Mac app that installs from a disk image, connects with one copied config block and keeps signing from the menu bar without a terminal.

## Operating Context

- **Setup spans two places.** The user copies the service config on the builder Mac, merges it into `signer-cfg.yml` on the SignTools host and restarts the service. The host may be another machine.
- **Jobs start elsewhere.** They are submitted in the SignTools web interface, not in this app.
- **Prerequisites.** Apple's Command Line Tools or Xcode, fastlane, Node.js with npm, Python 3 and curl. The app checks for the tools when it starts the worker.
- **Network.** A trusted LAN. Traffic, including the key, is unencrypted HTTP; the README recommends a VPN or TLS reverse proxy across untrusted networks.
- **Background use.** By default, closing or minimizing the window hides the Dock icon and signing continues.

## Capabilities and Constraints

### Fixed constraint

Stay compatible with upstream: the SignTools web service and its `builder.selfhosted` config, the SignTools-CI signing scripts and the standalone command-line worker.

### What the app does

- Starts, stops and retries the worker; starts it on launch by default.
- Shows six states: starting, listening, signing, stopping, stopped and failed. While listening, it also shows whether SignTools has connected and whether the last job failed.
- Explains failed jobs with a reason and a log, with keys, account names and passwords hidden.
- Sends a notification and marks the menu bar stamp for failures while the window is out of sight.
- Detects a lost network address, offers the new one and resumes when the old one returns.
- Can open at login; this is off by default.
- Signs one job at a time and shows elapsed time and the number of queued jobs.
- Cancels the current job without stopping the builder.
- Lists recent activity, filterable to jobs, with copy, clear and undo. It keeps up to 100 entries between launches.
- Shows setup steps until SignTools connects, then folds connection details away.
- Restarts a worker that stops unexpectedly, up to three times, before asking for attention.
- Keeps the Mac awake while signing and, optionally, while waiting for jobs.
- Edits the listening address, port and authentication key. The key is masked and can be regenerated.
- Copies the service config, URL or key.
- Advertises the builder on the LAN through Bonjour.
- Asks for confirmation before stopping, quitting or restarting would cancel active or queued jobs.

### Limits to design around

- The app reports when a job starts, succeeds, fails or is cancelled, but not its progress. A job has a number until the signer has downloaded the app and its name is known.
- The builder requires its key on every HTTP route.
- Connection settings are stored in a file readable only by the user's account.

### How it works today, open to change

- SwiftUI and AppKit with no third-party Swift packages, a universal binary and macOS 13 or later.
- One compact window for status, connection and activity, with connection editing in a sheet and settings in a separate window.

### Terminology

- **Builder:** this app and the worker it runs. **SignTools** or **service:** the web service that sends jobs.
- **Service config:** the YAML block copied into `signer-cfg.yml`.
- **Authentication key**, **Builder URL**, **Activity**, **job**, **queued**.

## Brand Commitments

- The name is **SignTools Builder**. It is a fork of the upstream SignTools builder and credits it.
- The rubber stamp and paper artwork is the current identity, used in the app icon, status illustration and menu bar icon. It is not a binding commitment; future design work may propose replacing it.

## Evidence on Hand

- Screenshots: `docs/builder-light.png`, `docs/builder-dark.png`.
- Artwork sources: `macos/Assets/Builder.svg`, `macos/Assets/Stamp.svg`, `macos/Assets/Paper.svg`, `packaging/Installer.svg`.
- Release history: `CHANGELOG.md`. Setup and network guidance: `README.md`.
- There are no testimonials, usage numbers, benchmarks or press in the repository. Do not invent any.

## Product Principles

1. **Earn being forgotten.** Prefer changes that reduce how often the user needs to open the app.
2. **Finish setup in one pass.** The user is moving between two places, so make the next step and where it happens unmistakable.
3. **Speak up when it matters.** Stay quiet while signing works. When it doesn't, say what is wrong and what to do about it.
4. **Never lose work silently.** Anything that would cancel a job says so first.
5. **Stay a faithful SignTools builder.** Convenience never breaks compatibility with the upstream service, signer or command line.

## Accessibility & Inclusion

Preserve the support already in the code: VoiceOver labels and headings, Reduce Motion, light and dark appearances, and keyboard shortcuts. No formal standard such as WCAG has been set.
