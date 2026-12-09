# Debugging

Settings → Debug is `DebugSettings` in `FuentesArchive/Views/SettingsPages.swift`. The first row is `Version` plus `AppVersion.current` (`short (build)` from the app Info.plist). The runner is `DebugRun` in `FuentesArchive/Services/DebugSuite.swift`.

## Checklist

`DebugRun.checklist` runs these steps in order. Each step records pass/fail, milliseconds, and a detail string. A text report is written under Application Support `DebugReports/`.

| Id | What it does |
| --- | --- |
| `rumble-feed` | `syncAndWait(trigger: "debug")`. Fails if `lastError` is non-empty. |
| `rumble-file` | Walks Videos, Live, and Shorts, up to three pages per tab, and stops starting a new page once 40 videos are collected. Prefers any MP4-like rendition (`kind == mp4`, a URL containing `.mp4`, or a tar URL containing `mp4`). Downloads about the first 3 MB with `Range` and looks for an `ftyp` box, then deletes the data. If no MP4 exists, fetches an HLS playlist and passes when the body contains `#EXTM3U`. Fails only when nothing downloadable is found. |
| `youtube-file` | Resolves `DebugSamples.youtubeID` (`jNQXAC9IVRw`, “Me at the zoo”) through `YouTubeArchive.resolve` at cap 360 and downloads it if the HEAD length is at most 20 MB. Failures are appended to the YouTube log. |
| `photos` | Requests add-only Photos permission. |
| `storage` | Requires more than 50 MB free on the home volume. |
| `rumble-net` / `youtube-net` | HEAD the site. Passes on HTTP status below 500. |
| `settings` | Encodes and decodes a default `Settings`. Passes when appearance is `.dark`. |
| `background` | Reads `BGTaskSchedulerPermittedIdentifiers` from `Bundle.main` and, if that is empty, from the on-disk `Info.plist`. Passes when `.refresh` and `.processing` match by suffix, plus `.continued` on iOS 26 and later when the compiler is new enough to register `BGContinuedProcessingTask`. Also requires `UIBackgroundModes` `fetch` and `processing`. The detail line lists the ids that were used. |
| `widget` | `WidgetBridge.writeNow()`, then `AppGroup.inspect(force: true)`. The detail lists profile groups, binary groups, every candidate as container/defaults available or not, the chosen id, any other working groups, snapshot age, and saved count. Candidates from `embedded.mobileprovision` and the signed entitlements are tried first, including `group.com.SideStore.SideStore.<team>`, then `group.com.local.fuentesarchive` and the team-suffixed guesses. A candidate counts only after a file round-trip. The app writes the snapshot into every working group. The widget writes `widget-group.json` and the defaults key `fuentesarchive.widgetGroup` at timeline load; the report prints that as "Widget group", "Widget profile groups", "Widget bundle", and "Widget heartbeat", or "Widget group: no heartbeat yet" before the widget has reloaded. The step passes only when a container URL exists. |

## Logs

- `DebugLog` — sync, HTTP, download, and playback lines. Share/clear from the Debug page.
- `YouTubeLog` — Application Support `youtube-errors.json`. Each entry has a timestamp, URL, video id, stage (`parse`, `metadata`, `streams`, `select`), message, and `YouTubeKitPin.version`.

Verbose logging is a Settings toggle (`verboseLog`) honored by `DebugLog.detail`.

## YouTube sample vs Rumble sample

The YouTube sample is a short progressive file and is fully downloaded. The Rumble sample must not pull a full episode. It never uses the fixed long watch URL that older builds tried (`v7i5j76`).

## What the debug test cannot see

Unit tests in `FuentesArchiveTests` do not start `DebugRun` and do not touch the network. A green XCTest run does not mean the device checklist passed. The device checklist needs a real SideStore install to judge App Group and rewritten background-task ids.
