# Fuentes Archive

iOS app that saves public uploads and streams from Nicholas J. Fuentes into the Files app. Sideload the unsigned IPA with SideStore. The app does not ship a server.

| | |
| --- | --- |
| Version in this tree | 1.10.14 (25) |
| Bundle id | `com.local.fuentesarchive` |
| Widget | `com.local.fuentesarchive.widgets` |
| Channel | https://rumble.com/c/nickjfuentes/videos and https://rumble.com/c/nickjfuentes/livestreams |
| SideStore source | https://raw.githubusercontent.com/ry-pi/fuentes-archive/source/apps.json |
| Minimum iOS | 17 |

## What you can do

- The Fuentes tab syncs the Videos tab and the livestreams tab. Filters are All, Videos, Streams, Saved, Unsaved, and Failed. The first sync lists what is already there and does not download it. Later syncs queue a new public video or finished stream only when that content type's auto-download switch is on. Both switches start off. A streams fetch failure does not fail the video refresh. Manual downloads from other channels stay on Downloads and Player.
- Pick a quality before a download, including a pasted Rumble or YouTube link. The add-link button is on Downloads. YouTube uses a progressive MP4 with audio (YouTubeKit 0.4.11).
- Watch in the app with background audio, Picture in Picture, and lock-screen controls. The player can be dismissed without stopping audio; a button in the top-left returns to that video. Player can show a list or a thumbnail grid. A red checkmark marks a video completed once playback finishes, the playhead reaches the last two minutes, or you mark it from a long-press menu. Appearance chooses Fuentes, Downloads, Player, or hide everywhere. A finished download also stores its quality (resolution, source, container, bitrate, size, and date).
- Export or import a schema 1 JSON backup of settings and metadata. Media files stay on disk. Import queues a re-download for each backup video whose file is missing, using the saved quality when the backup recorded one.
- Home-screen widgets and a Live Activity read a snapshot from the App Group. If SideStore did not grant a group, the widget says so instead of pretending the library is empty.

Settings is one group of rows (Appearance, Downloads, Playback, Library, Sync & Backup, Debug) plus Restore hidden videos and Delete all saved files at the bottom.

## Docs

| File | Contents |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Targets, processes, tabs, package pin |
| [docs/MODULES.md](docs/MODULES.md) | Each source area and the types that own it |
| [docs/DATA_FLOW.md](docs/DATA_FLOW.md) | Sync, download, playback, widgets, backup |
| [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md) | CI, version bump, apps.json, SideStore App IDs |
| [docs/DEBUGGING.md](docs/DEBUGGING.md) | On-device debug checklist and logs |
| [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) | How to change the tree without breaking CI or SideStore |
| [docs/SETTINGS.md](docs/SETTINGS.md) | Every settings key and its default |
| [docs/DOWNLOADS.md](docs/DOWNLOADS.md) | Queue order, auto-download, and import re-download |
| [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md) | Ranked findings from the 1.10.13 audit |

## Run the parser checks

```bash
python3 scripts/verify_rumble.py
```

An unsigned IPA needs Xcode on macOS:

```bash
python3 scripts/gen_xcodeproj.py
bash scripts/build-unsigned-ipa.sh
```

GitHub Actions workflow `Unsigned IPA` (`.github/workflows/ipa.yml`) runs the fixture job, the simulator unit tests, and the unsigned IPA build.
