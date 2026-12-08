# SignTools Builder

Run a SignTools signing worker on your Mac when you need it. Open the app to accept jobs from your SignTools web service, see their progress, and stop the worker when you’re done.

**[Download for macOS](https://github.com/Mxlted/SignTools-Builder/releases/latest)** · macOS 13 or later · Apple silicon and Intel

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/builder-dark.png">
  <img src="docs/builder-light.png" width="654" alt="SignTools Builder showing the builder URL, connection controls, and recent activity">
</picture>

## Install on the builder Mac

1. Install Apple’s Command Line Tools with `xcode-select --install`, or use an existing Xcode installation.
2. Install fastlane, Node.js with npm, Python 3, and curl. If you use Homebrew, `brew install fastlane node` supplies the first two. The app checks for these tools when it starts the worker.
3. Open the DMG, drag **SignTools Builder** to **Applications**, and open it. Allow local network access if macOS asks.

## Connect your SignTools service

1. On the builder Mac, check the **Builder URL**. The app initially selects a private IPv4 address on the primary network and port `8090`. If it shows `127.0.0.1`, use **Edit** to select a LAN address reachable from the machine hosting SignTools.
2. Click **Copy Service Config**. On the SignTools host, merge the copied `builder.selfhosted` block into `signer-cfg.yml`. Its `server_url` must also be reachable from the builder Mac so the worker can download and return jobs. Restart the SignTools service after saving. [SignTools service configuration](https://github.com/SignTools/SignTools/blob/master/INSTALL.md#21-configuration-file)
3. Submit a signing job through the SignTools web interface. **Activity** shows when the job starts and finishes. **Stop Builder** cancels the active job and clears the queue. **Start Builder** resumes listening. Quit with **⌘Q** when you’re finished.

While listening on the LAN, the app advertises `_signtools._tcp.local.` through Bonjour. Devices on the same network can browse for it with `dns-sd -B _signtools._tcp local.`. The web service uses the URL and key you configured.

## Network and signing credentials

The builder requires its authentication key on every HTTP route. Use it on a trusted LAN. HTTP carries the key and signing traffic in clear text. For access across untrusted networks, protect the connection with a VPN or a TLS reverse proxy.

The app generates a random key on first launch and stores it with the connection settings in `~/Library/Application Support/SignTools Builder/connection.json`, readable only by your user account. The signer imports signing credentials into a temporary keychain for each job and updates the user’s keychain search list. A dedicated macOS account keeps this work separate from everyday signing.

## Source and command line

This is a fork of SignTools’ self-hosted builder. The native app wraps the Go worker and includes a pinned copy of the upstream signing scripts. The original command-line entry point is also available. [Build and packaging instructions](docs/building.md) · [Upstream builder](https://github.com/SignTools/SignTools-Builder) · [SignTools-CI signer](https://github.com/SignTools/SignTools-CI)
