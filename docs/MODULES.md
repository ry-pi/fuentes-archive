# Modules

Paths are relative to the repo root. Line numbers drift; names below are the stable ones.

## App entry

- `FuentesArchive/App/FuentesArchiveApp.swift` — SwiftUI `App`, scene phase, widget reload on active and background.
- `FuentesArchive/Services/BackgroundScheduler.swift` — `AppDelegate`, `BGTaskScheduler` registration, Photos import. Task ids are resolved at runtime by suffix (`.refresh`, `.processing`, `.continued`) because SideStore rewrites the identifier strings. See `BackgroundTaskIDs`.

## Model and persistence

- `FuentesArchive/Model/Library.swift`
  - `Settings` — every key and default is in `docs/SETTINGS.md`. `autoDownloadVideos` and `autoDownloadStreams` default false.
  - `VideoRecord` — one catalog row. `watched` defaults false via `decodeIfPresent`. `playbackSeconds` is the resume point. `manuallyAdded` opts a pasted link out of sync cleanup. `queuedAt` is the Downloads sort key. `isStream` marks a livestreams-tab row. `FuentesFeed.shows` hides a manual download that is not from Fuentes.
  - `LibraryStore` — `Application Support/FuentesArchive/library.json`. `update` holds a lock while it mutates state and encodes JSON, then writes the file and calls `onChange` on the main thread.
  - `ArchiveTransfer` — schema **1** export/import. Media files are not in the JSON. Missing files clear `relativePath` and quality when the row is not an in-progress partial.
  - `WatchMark` — watched when playback finishes or the playhead is within 120 seconds of the end. The flag is not cleared by playback.
  - `QualityLabel.display` — never shows `0p`. Audio labels become `Audio`.

## Parsing

- `FuentesArchive/Parsing/ListingParser.swift` — Videos-tab HTML. Prefers the `application/json` payload inside the page. Falls back to thumbnail tags. Sync reads `Channel.videosPage` and `Channel.livePage`. The livestreams parse keeps live rows; the Videos parse still drops them.
- `FuentesArchive/Parsing/HTMLScanner.swift` — Cloudflare challenge detection, canonical URL, next page, brace extraction.
- `FuentesArchive/Parsing/RumbleLink.swift` — pasted Rumble URLs, `RemoteVideo`, `ArchiveMatch`, `Retention`.
- `FuentesArchive/Parsing/StreamResolver.swift` — embed player JSON (`ua`), variant selection, `DownloadChoice`, `DownloadOffers`, HLS helpers, `RetryPolicy`.
- `FuentesArchive/Parsing/TSRemuxer.swift` — MPEG-TS pieces to MP4 or M4A. If remux fails, the downloader concatenates a `.ts` file.
- `scripts/rumble_parse.py` — Python twin of the listing and stream rules, used by `scripts/verify_rumble.py`.

## Networking and downloads

- `FuentesArchive/Services/RumbleClient.swift` — HTML fetch, oEmbed, embed JSON, HEAD content length. User-Agent is a mobile Safari string.
- `FuentesArchive/Services/YouTubeArchive.swift` — `YouTubeLink.videoID`, `YouTubeArchive.catalog` / `resolve`, `YouTubePicker`, `QualityDefault`, `YouTubeLog`.
  - Manual downloads list only progressive, natively playable MP4 that include audio and video.
  - `resolve(capHeight:)` still picks the highest such stream at or under the Settings cap (or the next size up). The add-link sheet does not use that as the only choice; it preselects `QualityDefault.closestID` and downloads the row the user picks.
  - `YouTubeKit.Stream.filesize` is not public. YouTube rows show size unknown unless a later HEAD fills it. Rumble sizes come from embed metadata or HEAD of a direct file.
- `FuentesArchive/Services/DownloadManager.swift` — two sessions:
  - `session`: background configuration `com.local.fuentesarchive.downloads`. Direct files, resume data, and HLS segments are `downloadTask`s on this session. `taskDescription` holds the `TaskNote`.
  - `transfer`: a foreground session kept so `liveTasks` can still see an older in-flight task. New byte tasks are not started on it.
  - Direct files keep `resume.data` on pause. HLS/tar keep `seg-#####.part` files and `manifest.json`.
  - Up to 8 segment tasks in flight. Segment failures retry 4 times unless HTTP 404 or 410.
- `FuentesArchive/Services/AppModel.swift` — sync, queue, `pump` / `start`, link sheet fetch, import/export. `maxConcurrent` is clamped to 1...4 in `pump`.

## Player

- `FuentesArchive/Services/Playback.swift`
  - `PlaybackSession` — `AVAudioSession` category `.playback`, mode `.moviePlayback` or `.default` for audio-only.
  - `VideoPresentation.enableTracks` — sets `isEnabled = true` on non-audio `AVPlayerItemTrack`s.
  - `PlayingItem` — `AVPlayer`, background policy `.continuesIfPossible` when Settings background audio is on (the default).
  - `PlaybackCenter` — keeps the current `PlayingItem` after the player is dismissed with the background button, and publishes whether the top-left return button should show.
  - `PiPController` — `AVPictureInPictureController` on the player layer.
  - `NowPlayingController` — lock-screen title, artwork, skip, scrub.
- `FuentesArchive/Views/PlayerTab.swift` — list or grid (`playerGrid`), `PlayerLayerHost` / `PlayerLayerView` (`layerClass` is `AVPlayerLayer`). Video UI re-enables tracks on open, foreground, and PiP restore. The chevron leaves the player without stopping audio.

## UI

- `FuentesArchive/Views/ArchiveViews.swift` — Fuentes tab, Downloads (including the add-link button), Settings root, add-link sheet, theme colors, background playback button.
- `FuentesArchive/Views/SettingsPages.swift` — Appearance, Playback, Library, Sync & Backup, Debug subpages. Downloads and schedule controls live in `ArchiveViews.swift` (`AutoDownloadSettings`).
- Settings root is one inset-grouped section of six links, then a separate destructive group: Restore hidden videos, Delete all saved files. Both use confirmation alerts.

## Widgets and Live Activity

- `FuentesArchive/Shared/ArchiveSnapshot.swift` — shared by both targets. `ArchiveSnapshot`, `SnapshotStore`, `AppGroup`, `DownloadActivityAttributes`, `SnapshotBytes`.
- `FuentesArchive/Services/WidgetBridge.swift` — app-only. Writes the snapshot and calls `WidgetCenter.shared.reloadAllTimelines()`. Thumbnails are skipped or JPEG-shrunk above about 180 KB.
- `FuentesArchiveWidgets/WidgetsBundle.swift` — widget bundle and `SnapshotProvider` (30 minute timeline, plus reloads from the app).
- `FuentesArchiveWidgets/ArchiveWidgets.swift` — Latest video, download ring, latest three, stats, recent list, adaptive medium widget, lock screen.
- `FuentesArchiveWidgets/DownloadActivity.swift` — Live Activity. `Activity.request` uses `pushType: nil`.

If no app-group container can be opened, widgets show “App Group unavailable” and “Open the app once” instead of an empty library.

## Debug

- `FuentesArchive/Services/DebugSuite.swift` — in-app checklist (feed, Rumble sample, YouTube sample, Photos, storage, reachability, settings JSON, background ids, widget data).
- `FuentesArchive/Services/DebugLog.swift` — text log for sync and download events.

## Tests and fixtures

- `FuentesArchiveTests/ArchiveTests.swift` — offline XCTest. No live network.
- `FuentesArchiveTests/Fixtures/` — saved HTML and player JSON.
- `scripts/verify_rumble.py` — Python fixture suite (10 tests). Optional `--live` hits rumble.com and treats a Cloudflare challenge as a skip.
