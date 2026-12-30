# Downloads

## Queue

A row enters the queue when the user downloads it, when an automatic sync queues it, or when a backup import finds a missing file. `queuedAt` is set at that moment. Progress updates change `updatedAt` and byte counts. They do not change `queuedAt`.

The Downloads tab, when sort is Status, uses `downloadRows()` (`AppModel.swift:325`): downloading, queued, paused, waiting for Wi-Fi, failed, then saved. Inside one status, older `queuedAt` comes first, then video id. A missing `queuedAt` sorts as the distant past. On launch, `backfillQueueOrder` copies `updatedAt` into `queuedAt` for rows that were already active.

`pump` (`AppModel.swift:860`) starts queued rows, and rows waiting for Wi-Fi when the network allows, up to `maxConcurrent` (clamped to 1...4). It currently walks those rows by publish date, which can differ from the list order.

## Automatic downloads

Both switches start off. A library saved before 1.10.13 has no `autoDownloadVideos` or `autoDownloadStreams` key, so both stay off after the upgrade.

1. Sync reads the Videos tab. New downloadable ids are candidates only when Videos auto-download is on, the sync is not the baseline, and the id was not already known.
2. Sync then reads the livestreams tab. A failure is logged and does not fail the video sync. New downloadable stream ids are candidates only when Streams auto-download is on.
3. `queueAutomatic` drops a candidate when its content-type switch is off, then applies the newer-than date and the newest-count limit.
4. The first successful sync sets `baselineReady` and does not treat the existing catalog as new. `backfillCount` is a separate first-sync path. See `docs/KNOWN_ISSUES.md`.

Live rows are listed and not downloaded. Finished streams are downloadable. Shorts are not listed.

## Manual quality

The Fuentes row and the add-link sheet store a `DownloadRequest` with the chosen URL, height, and label. `start` uses that URL when it is non-empty. A YouTube row is stored as `yt-<id>`. If that URL is empty, `start` resolves the watch URL again.

The add-link button is on the Downloads tab. A manual download from another channel stays on Downloads and Player. It appears on the Fuentes tab only when the channel name contains `fuentes` or the watch URL contains `nickjfuentes`.

## Import re-download

Export writes schema 1, including `savedQuality` and download status. Media files are not in the JSON.

After import, `restoreMissingDownloads` looks at each backup row that was downloaded or has `savedQuality`. If that id is in the library and the file is not on disk, the row is queued. `queuedAt` values are spaced by a millisecond so the Downloads order stays stable.

- A Rumble row with a saved height gets a request with an empty URL and that height. `start` uses the height as the cap.
- A YouTube row clears the request so `start` resolves a fresh URL, using the saved height when it has one.
- If there is no saved height, the Settings quality cap is used.

The pass queues the rows and returns. It does not resolve every URL on the main thread before the UI can draw. `pump` still respects Wi-Fi only and the concurrency limit.
