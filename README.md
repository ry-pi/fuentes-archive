# Fuentes Archive

An iOS app that watches **Nicholas J. Fuentes’ Rumble Videos tab** and saves new public uploads into the Files app. It is meant to be sideloaded with [SideStore](https://sidestore.io) using a free Apple ID. The IPA is unsigned on purpose. SideStore re-signs it.

The channel this build is locked to:

| | |
| --- | --- |
| Name | Nicholas J. Fuentes |
| Slug | `nickjfuentes` |
| **Videos tab (the only listing the app requests)** | https://rumble.com/c/nickjfuentes/videos |
| Shorts (not downloaded) | https://rumble.com/c/nickjfuentes/shorts |
| Live (not downloaded) | https://rumble.com/c/nickjfuentes/livestreams |
| All (not downloaded) | https://rumble.com/c/nickjfuentes |
| About | https://rumble.com/c/nickjfuentes/about |

Checked on 11 November 2026 against the live Videos tab. The canonical URL and `og:url` are both `https://rumble.com/c/nickjfuentes/videos`. The first four titles were:

1. Nick Fuentes on the Alex Jones Show (4,023 seconds, 1:07:03)
2. Trump CUCKS on Deportations, Embraces AMNESTY (3,575 seconds, 59:35)
3. I WAS RIGHT ABOUT EVERYTHING!!!
4. Trump BLAMES Voters for Crushing Defeat

The page also links pages 2, 3, 4, and 48 (25 videos per page).

## What it does

- On launch, on pull-to-refresh, and from a background refresh, it reads the Videos tab and remembers every video it sees.
- The first successful sync is a **baseline**. Videos already on the channel are listed and are not downloaded. Later syncs walk forward until a page is entirely videos already seen, and queue every new public video in that span (so a burst that spills past page 1 is not missed). This is so the first launch does not try to save a thousand multi-gigabyte files. Hiding a video remembers its id, so restoring it does not immediately download it again.
- Tap a video to choose a rendition. Each height is one row. A direct MP4 or WebM is downloaded as that single file. If Rumble only published HLS, the row says HLS and the pieces are fetched in parallel, then saved as MP4. Audio only saves the AAC track as M4A. Sizes come from Rumble’s format metadata, or a HEAD of a direct file. The playlist’s own length is not shown. A video that is already saved stays listed, with Play and Delete, and you can download a different variant beside it. Automatic downloads still use the quality chosen in Settings, not this sheet.
- Settings → **Auto-Download** controls the automatic downloader: on or off, how often to check, quality, audio-only, Wi-Fi or cellular, a newest-date cutoff, a newest-N limit, how many downloads run at once, deletion of watched or old files, a storage cap, and notifications. Each control changes what the downloader actually does.
- On iOS 26, an active download is submitted as a continued-processing task so the system can show its progress. Older iOS keeps the background URL session and the refresh task.
- The library header shows the last successful sync as a local date and time, for example `Last successful sync 2026-11-11 8:21 PM`. A failed sync does not change that time.
- The **Downloads** tab lists queued, active, paused, waiting, failed, and finished items, with progress, speed, and time remaining. Each row shows transferred megabytes, such as `35/102 MB`, or just the downloaded amount when the total is unknown. The quality label is a real resolution or `Audio`. The two storage bars measure the app footprint and the media files, including in-progress partials.
- A widget extension (`com.local.fuentesarchive.widgets`) adds home-screen and lock-screen widgets, and a Live Activity for the download in progress. The wide “Now and recent” widget shows the active download (title, bar, megabytes, queue) and otherwise the three newest videos. Timelines reload when a download starts, while bytes move, and when it finishes. The Live Activity uses the same megabyte line. Widgets and the activity read a small snapshot from the app group `group.com.local.fuentesarchive`. SideStore rewrites that group id when it signs the IPA; the app reads the group from the installed provisioning profile when it can, and from `ArchiveAppGroup` in Info.plist otherwise. If the container is missing, the app keeps running and the widgets stay empty. One extension uses one extra App ID.
- Settings → Theme is Light, Dark, or OLED. Dark is the default and uses iOS greys. OLED uses black. The accent stays red. Lists, rows, and the tab bar use that same palette. The title sits on the toolbar row, with search directly under it on Videos, Downloads, and Player. The videos screen shows `Synced:` and the time of the last successful sync.
- Settings is a short menu. Theme, Downloads, Playback, Library, Sync & Backup, and Debug each open their own page. The + button accepts a YouTube watch, youtu.be, or Shorts link as well as a Rumble link. YouTube downloads use a progressive MP4 with audio. Debug keeps a YouTube error log and a step-by-step test.
- **Add video** (the + button) takes a Rumble link, including a live replay or another channel. The video is marked as added by hand. Sync will not treat it as a new channel upload, and automatic cleanup will not delete it. A link that is already saved is left as it is.
- Playback keeps going with the screen locked or the app in the background. The lock screen shows the title, artwork, and position, and it can play, pause, skip, and scrub. Video can move into Picture in Picture, including when you leave the app, and the player is still there when you come back. Settings → Playback turns background audio, automatic Picture in Picture, skip length, headphone pause, resume after a call, remembered position, and default speed on or off. The defaults match the previous behavior. Older backups that lack those keys keep the defaults.
- Settings → **Export / Import** writes a JSON backup of settings, watched state, playback positions, the last sync, and download metadata. It does not include media files. Import checks schema version 1 and asks whether to merge or replace. Pause and Resume are per item, and Pause all / Resume all cover the list. Pause survives a relaunch: a single file keeps URLSession resume data, and a segmented download keeps the pieces it already wrote and continues at the next missing piece. Stop cancels the transfer and deletes the partial. The tab badge counts items that are downloading or queued.
- The **Player** tab lists only finished files that are still on the phone. Video opens full screen. Audio uses its own player (artwork, scrubber, play/pause, 15-second skip, speed) and keeps playing on the lock screen. Playback position is remembered. The silent switch does not mute it.
- Files are written to the app’s Documents folder (`On My iPhone → Fuentes Archive → Videos`) because `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are set. They show up in the Files app.
- Optional: also copy a finished file into Photos. Off by default.
- Search, sort, filters, per-video delete, hide, storage totals, and a refresh log.
- A **local** RSS file of the Videos tab can be written into Documents and shared. That file is generated by the app. It is not a Rumble feed.

Wi-Fi only is on by default. A recent 67-minute video is about 2.0 GB at 1080p and about 1.0 GB at 720p. Default quality is **up to 720p**.

## How the listing is scraped

Rumble has no public API for a channel’s Videos tab. These were checked on 11 November 2026:

| URL | Result |
| --- | --- |
| `https://rumble.com/feeds/c/nickjfuentes` | **410 Gone** |
| `https://rumble.com/feeds/user/nickjfuentes` | **410 Gone** |
| `https://rumble.com/feeds/channel/nickjfuentes` | **410 Gone** |
| `https://rumble.com/api/Media/list?channel=nickjfuentes&type=videos` | JSON error: you must be signed in |
| `https://rumble.com/api/Media/search?channel=nickjfuentes` | Same sign-in wall |
| `https://rumble.com/api/Media/oembed.json?url=…` | Works, but for **one video**, not the channel |
| `/api/v1/…`, `/api/Listing/…`, `/-htmx/…` | 404 or an HTML error page |

There is no undocumented feed or lightweight JSON list that returns this Videos tab without the HTML page. The app scrapes that page.

The server HTML contains:

```html
<rum-videos-grid>
  <script type="application/json">{ "items": [ … ] }</script>
</rum-videos-grid>
```

Each item has `object_type`, `id`, `permalink_id`, `title`, `url`, `thumb`, `upload_date`, `duration`, `views`, `is_short`, `live`, `live_placeholder`, `livestream_status`, `visibility`, and `by`. After Rumble’s page script runs, that JSON node is removed and the same cards are `<rum-video-thumbnail video-title="…" video-id="…" url="…">` tags. The parser accepts both. It prefers the JSON, because that is what `URLSession` receives (it does not run the page’s JavaScript) and because the JSON carries members-only and premiere flags.

Items are dropped or held back:

- `is_short`, kind `short`, or a `/shorts` URL — not saved
- `live` or livestream status `live` — not saved
- `object_type` other than `video` — not saved
- `visibility` other than `public`, or availability `premium` / `subscribers` / `members` / `private` — shown as members-only, not downloaded
- `live_placeholder` or status `upcoming` / `scheduled` / `premiere` — shown as a premiere and retried on a later sync
- `is_processing` — waited on, not failed forever

Duplicate cards in the HTML are merged by video id. Tracking query `e9s` is stripped. Pagination uses `<link rel="next">`, then the smallest `?page=` number greater than the current page. The app stops when a page is entirely videos it already knows, or after the page limit (default 2, max 10).

## How the file URL is resolved

The listing’s `eid` field is **not** an embed id. Using it as one returns a different video. The numeric `id` and the `v…` permalink are the stable ids.

For each download:

1. `GET https://rumble.com/api/Media/oembed.json?url=<watch page>`
2. Read the embed id from the iframe, for example `https://rumble.com/embed/v7fz69o/` for “Nick Fuentes on the Alex Jones Show”.
3. Try `https://rumble.com/embedJS/u3/?request=video&ver=2&v=<embed id>`.
4. If that response is not JSON (Cloudflare often challenges it), open `https://rumble.com/embed/<embed id>` and parse the player object assigned to `p.f["<embed id>"]`. The assignment ends with `,loaded:v()`, which is JavaScript and is stripped before JSON parsing.

The player `ua` map is read the same way yt-dlp’s Rumble extractor reads `embedJS/u3` (`request=video&ver=2`):

- **mp4 / webm** — one progressive file, with `meta.size`, bitrate, and width/height. This is the download. One URLSession task, no remux.
- **tar** — skipped as a file format, matching yt-dlp. Those URLs are HLS chunklists (`r_file=chunklist.m3u8`). Their Content-Length is the playlist, a few dozen kilobytes, not the movie. `meta.size` on the entry is still the real rendition size and is what the sheet shows.
- **hls** — the fallback when no progressive file exists. The rendition’s media playlist is fetched as up to 8 parallel foreground downloads, then remuxed to MP4.
- **timeline** — a tiny MP4 scrub preview. Never selected.
- **audio** — a standalone AAC file, packaged to M4A.

A quality cap such as 720p applies to progressive files directly. When the only source is HLS, the master playlist is parsed and the same cap is applied there. The options sheet lists one row per height. Sizes come from `meta.size`, or from a HEAD of a direct file when that metadata is missing. Playlist and chunklist lengths are never shown.

Active downloads use a foreground URLSession so a single MP4, or eight HLS pieces at once, can run at line rate while the app is open. A background URLSession is still connected for tasks iOS already handed the app, but new transfers are not fed through `nsurlsessiond`, which was throttling the piece-by-piece path. iOS will suspend a foreground transfer when the app is suspended. A user pause is stored as its own status and is not resumed by Wi-Fi, launch, or a retry. Progressive files keep resume data from `cancel(byProducingResumeData:)`. Segmented downloads keep the pieces already written and continue at the first missing one. A failed piece is retried up to five times (30s, 2m, 10m, 30m, 2h). HTTP 404, 410, and 451 are not retried.

Settings → Debug log keeps a rotating text file (about 2 MB) of sync steps, the format that was chosen, download throughput, remux results, and background-task events. Verbose adds every HTTP request and progress sample. Copy, Share, and Clear are on that screen.

If the phone does not have room for the estimated size plus 64 MB, the download fails with a clear error instead of filling the disk.

## Background refresh, honestly

Two different mechanisms are easy to mix up:

1. **A download that has already started** runs in a foreground URL session while Fuentes Archive is open, which is what makes a large MP4 or a parallel HLS fetch actually fast. When iOS suspends the app, that transfer pauses. It resumes from the saved resume data or the next missing piece the next time the app is open. It also pauses on Low Power Mode only to the extent iOS suspends the process, and when Wi-Fi only is on and you are on cellular.
2. **Noticing a new upload** uses `BGTaskScheduler`: a `BGAppRefreshTask` (`com.local.fuentesarchive.refresh`, earliest 15 minutes) and a `BGProcessingTask` (`com.local.fuentesarchive.processing`, earliest 30 minutes, requires network, does not require power). iOS does **not** promise these will run on a schedule. They often wait hours. They may not run at all if the app is force-quit, if Background App Refresh is off, or if you rarely open the app. The practical way to catch a new video quickly is to open the app or pull to refresh.

There is no push entitlement. A free SideStore Apple ID cannot use push, and this app does not ask for it. The optional notification is a **local** notification fired when a download finishes while the app is running or woken for the background session.

You can see what the app attempted in **Settings → Background refresh log**.

To simulate a refresh in the debugger:

```
e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.local.fuentesarchive.refresh"]
```

## SideStore

Entitlements are empty. Background modes are Info.plist only (`fetch`, `processing`). There is no App Group, iCloud, associated domains, or push. Photos access is add-only and only if you turn the setting on.

A free Apple ID signature lasts about **7 days**. SideStore has to refresh the app before that or it will not open. That limit is Apple’s, not this app’s. SideStore also needs its pairing / anisette setup already working; this repo does not install SideStore itself.

### Install the IPA you already have

1. Build the IPA (below) or download the `FuentesArchive-unsigned-ipa` artifact from GitHub Actions.
2. Get `FuentesArchive-unsigned.ipa` onto the phone (AirDrop, iCloud Drive, or a direct download in Safari).
3. Open SideStore → the **+** or **My Apps** import → choose the IPA. You can also share the file from Files into SideStore.
4. Sign in with the Apple ID SideStore is using when it asks. It should be the free account already trusted on the phone.
5. Wait for the install. If iOS says the developer is untrusted: **Settings → General → VPN & Device Management** and trust the certificate.
6. Open **Fuentes Archive**. The first sync lists the Videos tab and does not download the back catalog. Pull to refresh, or tap **Download newest 5**.

### Add it as a SideStore source (for updates)

`sidestore/apps.json` is an AltStore/SideStore source. The app binary is the rolling GitHub Release asset:

- IPA: https://github.com/ry-pi/fuentes-archive/releases/latest/download/FuentesArchive-unsigned.ipa
- Source: https://raw.githubusercontent.com/ry-pi/fuentes-archive/source/apps.json (published by CI; edit sidestore/apps.json on main and bump the version)

In SideStore: **Sources → +** and paste the source URL. The bundle id must stay `com.local.fuentesarchive`. Each successful Actions run on `main` replaces the `latest` release, so that IPA URL keeps pointing at the newest unsigned build.

You do not need the source to install the first copy. The source is only for updates.

## Build the unsigned IPA

Requirements: macOS with Xcode 16 or newer. No paid developer account.

```bash
bash scripts/build-unsigned-ipa.sh
```

The IPA is written to `build/FuentesArchive-unsigned.ipa`. It is a zip of `Payload/FuentesArchive.app` with no signature. Do not open it in App Store Connect.

Unit tests on a simulator:

```bash
xcodebuild test \
  -project FuentesArchive.xcodeproj \
  -scheme FuentesArchive \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO
```

This repository’s GitHub Actions workflow (`.github/workflows/ipa.yml`) runs the parser fixtures, a live Rumble check, the XCTest bundle, and uploads the unsigned IPA as the artifact `FuentesArchive-unsigned-ipa`.

The machine that prepared this project is Linux and does not have `xcodebuild`, so the IPA was **not** built here. The Xcode project, the build script, and the workflow are what produce it.

Parser checks that do run here:

```bash
python3 scripts/verify_rumble.py          # saved responses
python3 scripts/verify_rumble.py --live   # the live Videos tab, oEmbed, embed qualities, and the removed feeds
```

`scripts/rumble_parse.py` is the same listing and stream logic the Swift parser is tested against. Fixtures live in `FuentesArchiveTests/Fixtures/`.

## Project layout

- `FuentesArchive/` — SwiftUI app (parser, downloader, library, screens)
- `FuentesArchiveTests/` — XCTest plus saved Rumble responses
- `scripts/build-unsigned-ipa.sh` — unsigned IPA
- `scripts/verify_rumble.py` — fixture and live checks
- `sidestore/apps.json` — SideStore source template
- `.github/workflows/ipa.yml` — CI

Minimum system: iOS 17. iPhone and iPad.

## Known limits

- **No IPA was produced in this environment.** There is no Xcode here. CI is set up to build it.
- **Cloudflare** sits in front of channel HTML from a lot of datacenter addresses. Direct fetches of the Videos tab from this network returned 403. A reader proxy could render page 1 (that is how the live titles were confirmed) but not page 2. The app uses `URLSession` with a Safari user agent, which is a normal iPhone client and usually gets the HTML. If a network still shows the challenge, the library is left alone and the error is shown. An empty parse is not treated as “the channel deleted everything”.
- **Page 2 of the live site** could not be rendered from here. Pagination is still covered: the live page-1 HTML has `rel=next` and links through page 48, and a same-crawl archive of page 2 (3 November 2026, 25 different videos, next page 3) is a fixture. The first title on that page is “I'M SICK OF THESE FREAKS!!!”, which is not on page 1 of that crawl.
- **Many current uploads have no progressive MP4.** yt-dlp skips the `tar` entry because it is an HLS playlist. This app does the same and downloads that rendition as parallel HLS pieces, then remuxes them to a regular H.264/AAC MP4 so Photos and the in-app player get a normal movie. A direct MP4 is saved as-is, with no remux. If remux fails, the app falls back to a concatenated `.ts` in Files and does not send that file to Photos.
- **The timeline MP4 is a trap.** It looks like a video file and it is not the episode. Tests lock that it is never chosen.
- **Background discovery is best-effort.** See above. Do not expect a new upload to appear within minutes if you never open the app.
- **Wi-Fi only and disk space.** A single episode can be 1–4 GB. The default will wait for an unmetered, unconstrained network.
- **Members-only and premieres** are not downloaded. If a premiere later becomes a public VOD, a later sync can queue it.
- **The whole back catalog is not downloaded automatically.** That is deliberate. Use Download newest, or raise the first-sync backfill, if you want older videos.
- **Seven-day SideStore expiry** still applies.
- **Rumble can change the HTML.** The parser accepts the JSON grid and the thumbnail tags. If both disappear, sync fails visibly instead of saving the wrong tab.
