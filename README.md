# OwnNotes

[![Mobile](https://github.com/nks-hub/ownnotes/actions/workflows/mobile.yml/badge.svg)](https://github.com/nks-hub/ownnotes/actions/workflows/mobile.yml)
[![Version](https://img.shields.io/github/v/tag/nks-hub/ownnotes?label=version)](https://github.com/nks-hub/ownnotes/tags)
[![Platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-blue)](#requirements)
[![Flutter](https://img.shields.io/badge/Flutter-3.47.7-02569B)](https://flutter.dev)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

> Edit Nextcloud notes on Android, iOS, Windows, macOS and Linux. Notes stay available offline. On the server, each note is a Markdown file and each category is a folder.

[Česky](README.cs.md)

![OwnNotes on desktop with categories, a note list and an open shopping checklist](docs/screenshots/en/desktop-notebook.png)

## Features

- 👥 **Accounts** - several Nextcloud accounts, sign-in through Login Flow v2, credentials in the Android Keystore or Apple Keychain
- 💾 **Offline** - local SQLite database, autosave, sync and manual conflict resolution
- ✍️ **Editor** - notes open as formatted Markdown. Click a paragraph to edit it with the toolbar or open the full source. The editor also supports checklists, templates, undo and in-note search.
- 🗂️ **Organizing** - categories, favourites, saved views and filters for attachments, tasks and sync state
- 📎 **Attachments** - transfer queue with a local cache, sharing through Nextcloud and a mobile share target
- 📱 **Device** - light and dark themes, side-by-side list and editor on wide screens, home screen widgets on Android and iOS
- 🔄 **Background sync** - Android WorkManager; the system decides when it actually runs
- 🌍 **Languages** - Czech, English and German
- 📊 **Telemetry** - optional Sentry and Rybbit, compiled in only when configured at build time and switchable off in Settings

Open items include full backup export, server trash and history, background sync on iOS and `notify_push`. See [TODO.md](TODO.md).

## Requirements

- Nextcloud server with the [Notes app](https://apps.nextcloud.com/apps/notes)
- Android 7.0 (API 24) or newer, iOS 15.0 or newer
- Windows 10 or 11 on x64, macOS 12 or newer on Intel or Apple silicon, or Linux x86-64. The Linux build targets Ubuntu 24.04 with GTK 3 and a Secret Service keyring. Voice notes use PulseAudio utilities and FFmpeg.
- Flutter 3.47.7 and Dart 3.13.5 for building (pinned in `.flutter-version`)

## Installation

- Android: [Google Play](https://play.google.com/store/apps/details?id=com.nkshub.nextcloudnotes)
- iOS and iPadOS: [App Store](https://apps.apple.com/app/ownnotes/id6824816611), test builds on [TestFlight](https://testflight.apple.com/join/sJGsK1Dq)
- Windows: use the installer or unpack the portable ZIP. Both are in [GitHub Releases](https://github.com/nks-hub/ownnotes/releases).
- macOS: unpack the ZIP and move OwnNotes to Applications.
- Linux: extract the tarball and run `./ownnotes/ownnotes` from the extraction directory.

Build from source:

```bash
git clone https://github.com/nks-hub/ownnotes.git
cd ownnotes/apps/mobile
flutter pub get
flutter run
```

## Configuration

Release builds read `apps/mobile/android/key.properties` (gitignored) with the upload keystore; there is no fallback to the debug key. `--android-project-arg=candidate=true` builds `com.nkshub.nextcloudnotes.candidate` ("OwnNotes Candidate"), which installs next to the store app.

Crash reporting and analytics stay off unless the build gets a configuration, see [`apps/mobile/telemetry.env.example`](apps/mobile/telemetry.env.example). The iOS signing team is passed on the `xcodebuild` command line as `DEVELOPMENT_TEAM`.

## Screenshots

| Notes | Categories |
| --- | --- |
| <img src="docs/screenshots/en/mobile-notes.png" width="270" alt="Notes on a phone, with excerpts, favourites and task counts"> | <img src="docs/screenshots/en/mobile-categories.png" width="270" alt="Category drawer with folders and the number of notes in each"> |

| Markdown preview in dark mode | Source editor |
| --- | --- |
| <img src="docs/screenshots/en/mobile-editor.png" width="270" alt="Rendered note with a shopping checklist and formatted paragraphs"> | <img src="docs/screenshots/en/mobile-source.png" width="270" alt="The same note with its Markdown headings, checklist syntax and formatting toolbar"> |

## Documentation

- [Implementation plan](docs/architecture/implementation-plan.md)
- [Synchronization invariants](docs/architecture/synchronization.md)
- [Development workflow](docs/architecture/development.md)
- [Candidate behavior and limitations](docs/architecture/candidate.md)
- [Evidence and remaining gates](docs/acceptance/status.md)
- [Protocol sources](contracts/notes/README.md)

## Related projects

[OwnTalk](https://github.com/nks-hub/nks-nextcloud-talk) is our client for Nextcloud Talk, with chat and calls from several accounts on Android, iOS, Windows, macOS and Linux.

## Development

```bash
git config core.hooksPath .githooks
bash tool/check.sh
bash tool/check_mobile.sh
```

`check_mobile.sh` serializes Flutter tests with `flock` where it is installed; on Windows run one checkout at a time.

## Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/my-change`)
3. Commit your changes (`git commit -m 'feat: add my change'`)
4. Push the branch (`git push origin feature/my-change`)
5. Open a Pull Request

The commit identity check in CI accepts only the maintainer's commits, so it stays red on outside pull requests.

## Support

- 📧 **Email:** dev@nks-hub.cz
- 🐛 **Bug reports:** [GitHub Issues](https://github.com/nks-hub/ownnotes/issues)
- ⭐ **Stars:** if you use OwnNotes, a star on GitHub helps other people find it.

## License

MIT License — see [LICENSE](LICENSE) for details.

## Star history

[![Star History Chart](https://api.star-history.com/svg?repos=nks-hub/ownnotes&type=Date)](https://www.star-history.com/?repos=nks-hub%2Fownnotes&type=date)

---

<p align="center">Made with ❤️ by <a href="https://github.com/nks-hub">NKS Hub</a></p>
