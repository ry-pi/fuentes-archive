# Data flow

## Sync

1. `AppModel.performSync` fetches `Channel.videosPage` (`https://rumble.com/c/nickjfuentes/videos`), then `Channel.livePage`. A streams failure is logged and does not set `lastError`.
2. `ListingParser.parse` builds `ListedVideo` rows. A Cloudflare interstitial sets `challenged` and does not wipe the library.
3. `upsert` updates titles and metadata in `LibraryStore` without clearing `watched`, playback position, or an in-progress download.
4. `AutoQueue.plan` decides which new video ids to queue, and only when `autoDownloadVideos` is on. Stream ids are queued only when `autoDownloadStreams` is on. The first success sets `baselineReady` and does not download the historical catalog.
5. `pump` starts up to `maxConcurrent` downloads when Wi-Fi allows (or when Wi-Fi-only is off).
6. `lastSync` updates only after a successful Videos pass. The Fuentes header reads that date as `Synced:`.

## Rumble download

1. `start` either reuses `VideoRecord.request` (manual quality) or calls `RumbleClient.resolve` with `Settings.quality.capHeight`.
2. `DownloadManager.begin`:
   - Direct MP4/WebM/M4A and HLS/tar segments use the background session `com.local.fuentesarchive.downloads` (max 8 segments). `TaskNote` is stored on `taskDescription` so a relaunch can match the task. `handleEventsForBackgroundURLSession` stores the completion handler and runs it from `urlSessionDidFinishEvents`. If the in-memory job is gone, the delegate rebuilds it from `manifest.json`.
3. Progress events hit `AppModel.handle` on the main queue. `TransferProgress.reconcile` reads `Content-Range` / `Content-Length`, adds a range start only when the task has not already included it, and clamps written bytes to the total. Library writes are throttled to about twice a second until the fraction is at least 0.999. Unknown totals still update the byte count.
4. The row text uses `SnapshotBytes.progress` (`35/102 MB`), not `ByteCountFormatter`, so it does not show “Zero KB”.
5. On finish, `MediaCheck` rejects a file with no duration or, for audio, no audio track. A good file is moved to `Documents/Videos` and the row becomes `.downloaded`.
6. Optional Photos copy runs only for `.mp4`.

Pause of a single file writes `Partial/<id>/resume.data`. Pause of segments cancels tasks and leaves `seg-#####.part`. `resume` prefers resume data, otherwise continues missing segment indexes from `manifest.json`.

`concatenate` writes a temporary file and deletes the segment pieces only after that file replaces the destination.

## YouTube download

1. The add-link sheet calls `fetchYouTubeLink` or `fetchRumbleLink`. Errors are `LinkFetchError` (a `LocalizedError`). YouTube failures are appended to `YouTubeLog` with the URL, video id, stage, message, and kit version.
2. `YouTubeArchive.catalog` uses `YouTubeKit.YouTube(videoID:methods:)` with `[.local, .remote]` when JavaScriptCore exists, otherwise `[.remote]`. Each progressive choice gets a size from a HEAD or `Range: bytes=0-0` response, otherwise bitrate times `lengthSeconds` (marked approximate). If that is missing, an adaptive video stream at the same height plus the best audio stream are summed.
3. The sheet lists `DownloadChoice` rows. The preselected id is `QualityDefault.closestID` against the Settings cap. Download calls `downloadFetched`, which inserts `yt-<11 char id>` and then `download(_:choice:)` so `request.url` is the chosen progressive MP4. `start` does not re-resolve that URL through Rumble.
4. If no progressive MP4 with audio exists, the sheet says so and does not mux DASH.

## Playback

1. `ArchivePlayer` adopts the `PlayingItem` held by `PlaybackCenter` for that file. The chevron dismisses the player and leaves audio running. Close stops it.
2. `PlayerLayerView`’s backing layer is an `AVPlayerLayer`. `layoutSubviews` sets the layer frame to the view bounds. The host asks for at least 220 points of height.
3. `VideoPresentation.enableTracks` runs on open, when the item is ready, when the scene becomes active, when Picture in Picture asks to restore the UI, and when playback resumes. Background audio is unchanged: the player policy stays `.continuesIfPossible` while that setting is on.
4. Leaving the app with background audio off pauses and deactivates the audio session (`setBackgroundHold`). Coming back reactivates it and re-enables video tracks.
5. `watched` is the completed flag, stored on the record and in schema 1 backups. Old backups decode it as false. Playback can set it; the user can set or clear it, and can reset `playbackSeconds` to 0. `savedQuality` is written when a download finishes and is omitted from older files.

## Widgets

1. `WidgetBridge.makeSnapshot` copies saved videos (up to 8), counts, last sync, and byte totals into `ArchiveSnapshot`.
2. `SnapshotStore.save` calls `AppGroup.inspect(force: true)`.
3. `AppGroup` tries groups from `embedded.mobileprovision` first, including `group.com.SideStore.SideStore.<team>`, then groups from the signed entitlements, then `ArchiveAppGroup` / `group.com.local.fuentesarchive` and the `group.<team>.…` guesses. The app and the widget use that same order.
4. A candidate is usable only when `containerURL(forSecurityApplicationGroupIdentifier:)` returns a directory and a probe file can be written and read back (`sharedProbe`). `UserDefaults(suiteName:)` is recorded as available only after that container round-trip also succeeds. A non-nil `UserDefaults` object alone is not treated as shared. `SnapshotStore.save` writes the snapshot into every group that passes.
5. The widget’s `SnapshotProvider` calls `SnapshotStore.loadRead()` and then `AppGroup.writeWidgetPulse()`, which records the group the extension resolved. No container and no snapshot means `groupAvailable == false`, and the views show the unavailable message.
6. The app reloads timelines on launch, scene active, scene background, sync, download progress (about every 8 seconds), and completion.

## Backup

`ArchiveTransfer.exportData` writes schema 1: settings (including appearance and playback), `lastSync`, watermark, known and ignored ids, log, and `VideoRecord`s. Import is merge or replace. Merge keeps a local `watched` flag if either side has it, and keeps the larger `playbackSeconds`. Replace uses the file as the source of truth after `imported` drops missing media. After either mode, `restoreMissingDownloads` queues each backup row that was downloaded, or that has `savedQuality`, when the file is not on disk. Details are in `docs/DOWNLOADS.md`.
