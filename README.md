# SignTools Builder

Run a SignTools signing worker on your Mac. Accept jobs from your SignTools web service, watch the queue, and keep signing from the menu bar.

**[Download for macOS](https://github.com/Mxlted/SignTools-Builder/releases/latest)** · macOS 13 or later · Apple silicon and Intel

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/builder-dark.png">
  <img src="docs/builder-light.png" width="660" alt="SignTools Builder showing signing status, connection controls, and recent job activity">
</picture>

## Install on the builder Mac

1. Install Apple’s Command Line Tools with `xcode-select --install`, or use an existing Xcode installation.
2. Install fastlane, Node.js with npm, Python 3, and curl. If you use Homebrew, `brew install fastlane node` supplies the first two. The app checks for these tools when it starts the worker and offers the command to install what is missing.
3. Open the DMG, drag **SignTools Builder** to **Applications**, and open it. Allow local network access if macOS asks.

## Connect your SignTools service

1. On the builder Mac, check the **Builder URL**. The app initially selects a private IPv4 address on the primary network and port `8090`. If it shows `127.0.0.1`, use **Edit** to select a LAN address reachable from the machine hosting SignTools.
2. Click **Copy Service Config**, also in the **Builder** menu. On the SignTools host, merge the copied `builder.selfhosted` block into `signer-cfg.yml`. Its `server_url` must also be reachable from the builder Mac so the worker can download and return jobs. Restart the SignTools service after saving. The window changes from **Waiting for SignTools** to **Ready to sign** once the service connects with the right key. [SignTools service configuration](https://github.com/SignTools/SignTools/blob/master/INSTALL.md#21-configuration-file)
3. Submit a signing job through the SignTools web interface. The window shows the app being signed, elapsed time and waiting jobs. Use **Cancel Job** to stop one job and keep the builder running. Choose **Jobs** in Activity to see results and durations. A failed job shows the reason and a **Show Log** button. The **…** menu copies the visible history or clears completed entries. The app keeps the last 100 entries between launches.

While listening on the LAN, the app advertises `_signtools._tcp.local.` through Bonjour. Devices on the same network can browse for it with `dns-sd -B _signtools._tcp local.`. The web service uses the URL and key you configured.

## Run in the background

Close or minimize the window to hide the Dock icon and keep signing. Click the stamp in the menu bar to check status, reopen the window, start or stop the builder, copy the service configuration, or quit.

Open **Settings** with the gear or **⌘,**. The first two options are on by default.

- Turn off **Minimize and close to menu bar** to keep the app in the Dock instead. Closing the window still leaves the worker running.
- Turn off **Start builder on launch** to open the app without accepting jobs until you click **Start Builder**.
- Turn on **Open at login** to bring the app back after the Mac restarts and you log in.
- Turn on **Keep this Mac awake** to prevent sleep while the builder waits for jobs. It always stays awake while signing.

If signing fails or the Mac loses its network address while the window is out of sight, the app sends a notification and marks the stamp in the menu bar. If the worker stops unexpectedly, the app restarts it up to three times. If the Mac’s address changes, choose the new one under **Connection**, then copy the service configuration to your SignTools host again.

Use **Stop Builder** to stop listening or **⌘Q** to quit the app. Stopping, quitting, or restarting after a connection change asks for confirmation if there are active or queued jobs. Continuing cancels those jobs.

## Network and signing credentials

The builder requires its authentication key on every HTTP route. Use it on a trusted LAN. HTTP carries the key and signing traffic in clear text. For access across untrusted networks, protect the connection with a VPN or a TLS reverse proxy.

The app generates a random key on first launch and stores it with the connection settings in `~/Library/Application Support/SignTools Builder/connection.json`, readable only by your user account. Recent activity is stored beside it in `activity.json`. The signer imports signing credentials into a temporary keychain for each job and updates the user’s keychain search list. A dedicated macOS account keeps this work separate from everyday signing.

## Source and command line

This is a fork of SignTools’ self-hosted builder. The native app wraps the Go worker and includes a pinned copy of the upstream signing scripts. The original command-line entry point is also available. [Build and packaging instructions](docs/building.md) · [Upstream builder](https://github.com/SignTools/SignTools-Builder) · [SignTools-CI signer](https://github.com/SignTools/SignTools-CI)
