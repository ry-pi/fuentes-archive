# Settings

`Settings` is stored inside `library.json` and in schema 1 backups. Every key is decoded with `decodeIfPresent`. A missing key uses the default below. The Debug checklist encodes a default `Settings` and passes when the decoded appearance is `dark`.

| Key | Default | Meaning |
| --- | --- | --- |
| `autoDownload` | `false` | Legacy flag. Still encoded. The queue reads the two keys below, not this one. |
| `autoDownloadVideos` | `false` | Queue new public videos from the Videos tab. Off when the key is missing, including on upgrade. |
| `autoDownloadStreams` | `false` | Queue new finished streams from the livestreams tab. Off when the key is missing. |
| `wifiOnly` | `true` | Start downloads only on Wi-Fi. |
| `quality` | `p720` | Cap for automatic Rumble downloads: `best`, `p1080`, `p720`, `p480`, `p360`. |
| `saveToPhotos` | `false` | Copy a finished `.mp4` into Photos. |
| `notify` | `true` | Older notification flag. New-download alerts use `notifyOnNew`. |
| `maxPages` | `2` | Listing pages fetched per tab each sync. Clamped to 1...10. |
| `backfillCount` | `0` | On the first sync only, also download this many newest unsaved items. See `docs/KNOWN_ISSUES.md`. |
| `dismissedIntro` | `false` | Hides the first-sync download buttons. |
| `verboseLog` | `false` | Extra lines in `DebugLog`. |
| `checkIntervalMinutes` | `15` | Earliest background refresh interval. |
| `autoAudioOnly` | `false` | Automatic downloads save audio only. |
| `autoNewerThan` | omitted | If set, automatic downloads skip items published before this date. |
| `autoNewestCount` | `0` | If greater than 0, automatic downloads keep only this many newest candidates. |
| `maxConcurrent` | `2` | Downloads started together. `pump` clamps the value to 1...4. |
| `deleteWatched` | `false` | Delete a channel file after playback passes 90% and the video is longer than 30 seconds. Manual downloads are kept. |
| `deleteAfterDays` | `0` | `0` keeps files regardless of age. |
| `storageCapGB` | `0` | `0` means no cap. |
| `notifyOnNew` | `true` | Notify when an automatic download is queued. |
| `backgroundAudio` | `true` | Keep playing when the app leaves the foreground. |
| `autoPictureInPicture` | `true` | Start Picture in Picture when the player leaves the screen. Ignored while background audio is off. |
| `skipSeconds` | `15` | Skip interval. Values other than 10, 15, or 30 become 15. |
| `pauseOnDisconnect` | `true` | Pause when headphones disconnect. |
| `resumeAfterInterruption` | `true` | Resume after an audio interruption that allows it. |
| `rememberPlayback` | `true` | Save `playbackSeconds`. |
| `playbackSpeed` | `1` | Default rate. Values other than 1, 1.25, 1.5, or 2 become 1. |
| `appearance` | `dark` | `light`, `dark`, or `oled`. An unknown value becomes `dark`. |
| `completedHidden` | `false` | Hide the completed checkmark on every tab. |
| `completedOnVideos` | `true` | Show the checkmark on the Fuentes tab. The Appearance toggle is labeled Fuentes. |
| `completedOnDownloads` | `true` | Show the checkmark on Downloads. |
| `completedOnPlayer` | `true` | Show the checkmark on Player, in both list and grid. |

Player grid versus list is not a `Settings` key. It is `@AppStorage("playerGrid")`, default false.

## Where the controls live

Settings is one group: Appearance, Downloads, Playback, Library, Sync & Backup, Debug. Restore hidden videos and Delete all saved files sit in a separate group under that.

- Appearance: theme, then Hide everywhere, Fuentes, Downloads, and Player for the completed checkmark.
- Downloads (`AutoDownloadSettings` in `ArchiveViews.swift`): Photos copy, Download newest 5, Auto-download videos, Auto-download streams, check interval, quality, audio only, Wi-Fi only, pages, first-sync backfill, date limit, newest-count limit.
- Playback, Library, Sync & Backup, and Debug are the pages in `SettingsPages.swift`.
