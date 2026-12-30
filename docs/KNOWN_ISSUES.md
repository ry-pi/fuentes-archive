# Known issues

Audit of the tree at 1.10.13 (build 24), commit `cd3fa5f`. No source was changed in that pass. Line numbers are from that commit.

Severity: **high** can lose a download, play the wrong thing, or start transfers the user did not ask for. **medium** is a wrong result or a stuck state with a workaround. **low** is stale text, a narrow edge, or a CI fragility.

## High

1. **First-sync backfill ignores the Videos and Streams switches.** `AppModel.performSync` calls `downloadNewest(snapshot.settings.backfillCount, automatic: true)` whenever this sync is the baseline and `backfillCount > 0` (`FuentesArchive/Services/AppModel.swift:681`). `downloadNewest` queues every unsaved downloadable row, including streams and manual downloads (`AppModel.swift:433`). Fix: skip the backfill unless the matching content-type switch is on, and do not include streams unless Streams auto-download is on.

2. **A resumed YouTube download reuses the stored progressive URL.** `start` re-resolves YouTube only when `request.url` is empty (`AppModel.swift:903`). A pause, a relaunch, or a retry keeps the old signed URL (`AppModel.swift:923`). Those URLs expire, so the resume fails. Fix: for ids that start with `yt-`, resolve again before `DownloadManager.begin`, using the saved height as the cap.

## Medium

3. **Merge import leaves an existing row marked downloaded when the file is gone.** Replace runs `prepared` / `ArchiveTransfer.imported`. Merge copies playback, watched, title, and date only (`AppModel.swift:515`). `restoreMissingDownloads` still queues the file if the backup recorded a download (`AppModel.swift:534`), but until that queue runs the row can still say Saved. Fix: run existing merge rows through `imported` before the re-download pass.

4. **Import replaces every setting, including on merge.** `importArchive` assigns `state.settings = payload.settings` for both modes (`AppModel.swift:497`). A backup made after the user turned auto-download on will turn it back on. Fix: on merge, keep the phone's settings, or ask before replacing them.

5. **The background return button can point at a stopped player.** `PlaybackCenter.leavePlaying` keeps `videoID` (`Playback.swift:597`). Picture in Picture `onStop` calls `engine.stop()` when the player UI is not visible (`PlayerTab.swift:331`) and does not clear `PlaybackCenter`. The top-left button stays up and reopens a stopped item. Fix: clear the center when playback stops, or hide the button when `engine.playing` is false and the player is not presented.

6. **Leaving the player forces background audio on.** `leavePlaying` calls `applyBackgroundPolicy(true)` even when Settings background audio is off (`Playback.swift:601`). Reopening the player does not put the setting back until that toggle changes (`PlayerTab.swift:353`). Fix: keep the user's background-audio policy, and only skip the pause that the close button performs.

7. **`downloadNewest` can queue streams and other-channel downloads.** The candidate filter is disposition and status only (`AppModel.swift:435`). The Fuentes intro buttons and first-sync backfill both use it. Fix: limit it to Fuentes feed rows, and apply the Streams switch when the row is a stream.

8. **A stream that also appears on the Videos tab never shows under Videos.** `upsert` sets `isStream` and never clears it (`AppModel.swift:767`). The Videos filter keeps `!isStream` (`AppModel.swift:129`). Fix: if the same id is listed on the Videos tab, clear `isStream` or let Videos include it.

9. **The widget reads only the group it chose.** `SnapshotStore.save` writes every working group (`ArchiveSnapshot.swift:596`). `loadRead` (`ArchiveSnapshot.swift:612`) reads `report.containerURL`, the first group that worked in that process. If the extension's first working group is not one the app could open, the widget shows an empty or stale snapshot. Fix: read the newest snapshot from every group the widget can open.

10. **The return-to-player tap does nothing if the video record is gone.** `PlayerTab` returns without clearing `pendingPlayID` when `model.video(id)` is nil (`PlayerTab.swift:39`). Fix: clear `pendingPlayID` and `PlaybackCenter` when the record is missing.

## Low

11. **Downloads start order is not the list order.** The Downloads list sorts active rows by `queuedAt` then id (`AppModel.swift:325`). `pump` starts queued rows by publish date (`AppModel.swift:860`). Fix: start in the same `queuedAt` order the list uses.

12. **The top-left playback button stays up when the video is paused.** The overlay checks `backgrounded` and `playerPresented` only (`ArchiveViews.swift:204`). Fix: also require that the shared player is playing.

13. **A manual download with no channel name is hidden from Fuentes.** `FuentesFeed.shows` needs `fuentes` in the channel name or `nickjfuentes` in the watch URL (`Library.swift:267`). A Rumble oEmbed with a missing author, and every YouTube link (author stored as `YouTube`), stays off the Fuentes tab even when the video is his. Fix: treat a manual row as Fuentes when its id is already in the feed, or store the YouTube channel name.

14. **`sidestore/apps.json` still says livestreams are not downloaded.** The app description and subtitle were not updated for the Fuentes tab (`sidestore/apps.json:15`). Fix: describe videos and streams, and say auto-download starts off.

15. **The Python listing twin still drops live rows.** `scripts/rumble_parse.py` returns no item for a live disposition. Swift keeps live rows when the page URL contains `/livestreams` (`ListingParser.swift`). Fix: teach the Python parser the same page rule so fixture checks cover streams.

16. **CI simulator pick is a string grep.** The IPA job takes the first `simctl` line containing `iPhone` (`.github/workflows/ipa.yml:61`). A header or an unavailable device name can make the destination empty. Fix: ask `simctl` for one available iPhone UDID in JSON.

17. **Every push to `main` deletes and recreates the GitHub release and force-pushes `source`.** The publish step runs for docs-only commits too (`ipa.yml:127`). A failed `gh release create` after `gh release delete` leaves no release for that tag. Fix: publish only when the version or build changed, and create the new release before deleting the old one.

18. **`docs/BUILD_AND_RELEASE.md` used to say older `versions` entries point at `/releases/latest/`.** The committed `apps.json` has versioned URLs only. The publish script can still rewrite a `/latest/` URL if one appears.

## Checked and not filed

- No `try!`, `as!`, or `fatalError` in the app or widget Swift sources.
- Auto-download defaults are off. A settings file that only contains `"autoDownload": true` still decodes `autoDownloadVideos` and `autoDownloadStreams` as false. Queueing checks the matching switch (`AppModel.swift:804`).
- Downloads list order uses `queuedAt` and video id, so progress writes do not reorder rows.
- Fuentes filters are All, Videos, Streams, Saved, Unsaved, Failed, and `videos()` applies `FuentesFeed.shows` before the filter.
- `appPermissions` is an object, and its entitlements include `com.apple.security.application-groups`.
- The debug Settings step only requires appearance `.dark` after a round trip, so the new keys do not fail it.
