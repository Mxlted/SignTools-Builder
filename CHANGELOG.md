# Changelog

## [1.4.1](https://github.com/Mxlted/SignTools-Builder/releases/tag/v1.4.1) (2026-12-22)

- Follow the setup steps in the window until SignTools connects. After that, connection details fold away to leave room for Activity.
- See which app is being signed, cancel one job without stopping the builder, and find out why a job failed. Keys, account names and passwords used for the job are hidden from its log.
- Keep Activity between launches, with dates on older entries and undo for Clear History.
- Get a notification and a mark on the menu bar stamp when something fails while the window is out of sight.
- Recover from more problems: a changed network address, a stopped worker, a port conflict or missing tools.
- Open the app at login and keep the Mac awake from the new Settings window.
- Use the new Builder and Help menus, VoiceOver announcements and Increase Contrast.

## [1.4.0](https://github.com/Mxlted/SignTools-Builder/releases/tag/v1.4.0) (2026-12-13)

- Redesigned the Mac window and app icon around a signing stamp, with light and dark appearances.
- Minimize or close to the menu bar and control the worker from the stamp. Turn off automatic startup in Settings to start the builder manually.
- See queued jobs, elapsed time, and job results. Filter or copy activity and confirm before interrupting signing.
- Get help connecting SignTools, identify unavailable addresses, and generate a replacement key before saving.

## [1.3.0](https://github.com/Mxlted/SignTools-Builder/releases/tag/v1.3.0) (2026-12-08)

- Run the self-hosted signing worker from a native macOS window with Start, Stop, and live job activity.
- Discover the builder on the LAN with Bonjour and copy its authenticated connection settings into SignTools.
- Install on Apple silicon or Intel from a universal disk image, with a two-color icon and light and dark appearances.

## [1.2.0](https://github.com/SignTools/SignTools-Builder/compare/v1.1.21...v1.2.0) (2026-11-11)


### Features

* require the key for every route and show the last job's live log in /status ([c7d2369](https://github.com/SignTools/SignTools-Builder/commit/c7d2369e3090517453333592893c9c3f6909b514))


### Bug Fixes

* bump deps ([03cd6e6](https://github.com/SignTools/SignTools-Builder/commit/03cd6e69095ba53aa89f5c6726bb9b68e3e40711))
* don't crash when a job runs before secrets are set ([ed9ca06](https://github.com/SignTools/SignTools-Builder/commit/ed9ca06da157f13e4965e5bd32b59fa7732c0b1b))
* pin deps ([3df34d2](https://github.com/SignTools/SignTools-Builder/commit/3df34d206e111dd0ab9d954bac54c77d84a8b06d))

## [1.1.21](https://github.com/SignTools/SignTools-Builder/compare/v1.1.20...v1.1.21) (2026-11-05)


### Bug Fixes

* bump deps ([c00ddc1](https://github.com/SignTools/SignTools-Builder/commit/c00ddc17437ee892abb2498b794279f655d9f19f))
