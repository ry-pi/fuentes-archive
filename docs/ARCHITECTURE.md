# Architecture

Fuentes Archive is one iOS app plus a widget extension. There is no server. The phone scrapes the Nicholas J. Fuentes Rumble Videos tab and livestreams tab, stores metadata in a JSON file, and downloads media into the app Documents directory.

Current release in the tree: marketing version **1.10.14**, build **25** (`scripts/gen_xcodeproj.py`). A downloaded `VideoRecord` stores optional `savedQuality` (height, label, source, container, bitrate, file size, download date) and `watched` for completed status. Old library JSON omits both and still decodes. Settings stores `completedHidden` plus per-tab `completedOnVideos`, `completedOnDownloads`, and `completedOnPlayer`; missing keys default to showing the checkmark on every tab. Bundle id `com.local.fuentesarchive`. Widget bundle id `com.local.fuentesarchive.widgets`. Deployment target iOS 17. Swift concurrency checking stays `minimal` so the unsigned IPA job is not blocked by actor isolation on `DownloadManager` and `LibraryStore`.

## Targets

| Target | Product | Sources |
| --- | --- | --- |
| App | `FuentesArchive.app` | `FuentesArchive/**` plus `FuentesArchive/Shared/ArchiveSnapshot.swift` |
| Widget | `FuentesArchiveWidgets.appex` | `FuentesArchiveWidgets/**` plus the same `ArchiveSnapshot.swift` |
| Tests | `FuentesArchiveTests` | `FuentesArchiveTests/**`, host is the app |

`scripts/gen_xcodeproj.py` is the project generator. Do not hand-edit `project.pbxproj` and expect it to survive the next generation.

The widget bundle type is flattened on purpose. `GalleryWidgets` is a `WidgetBundle`, but `ArchiveWidgetsBundle` inserts `GalleryWidgets().body` instead of nesting the bundle. Nesting `WidgetBundle` inside `WidgetBundle` failed CI.

## Processes

```text
Rumble HTML / oEmbed / embed JSON
YouTubeKit 0.4.11 (local JavaScriptCore, then remote)
        │
        ▼
AppModel  (@MainActor)  ── LibraryStore (library.json)
        │                      Documents/Videos
        ▼
DownloadManager (URLSession delegate queue)
        │
        ▼
WidgetBridge ── App Group container or UserDefaults suite
        │
        ▼
Widget extension reads ArchiveSnapshot only
```

`AppModel` is the only object the SwiftUI tabs observe. `LibraryStore` is the disk lock. `DownloadManager` is a singleton `URLSession` delegate and is not isolated to the main actor. It hops UI events back with `DispatchQueue.main.async` in `emit`.

## Tabs

`RootView` is a `TabView` with four sections (`ArchiveSection`): Fuentes, Downloads, Player, Settings. Compact inline titles. Search sits under the title on Fuentes, Downloads, and Player. The Fuentes header text is `Synced: <date>` or `Synced: not yet` (`ArchiveViews.swift`). While a video was left playing, a button in the top-left of `RootView` opens that player again.

Theme is red-accent dark greys (`Theme.gold` is `Color(red: 0.86, green: 0.16, blue: 0.20)`), with Light / Dark / OLED. OLED backgrounds are black. Dark uses iOS greys. Default appearance is dark.

## What the app will not download by itself

Automatic sync reads `https://rumble.com/c/nickjfuentes/videos` and then `https://rumble.com/c/nickjfuentes/livestreams`. Shorts and the All tab are not part of that sync. The debug Rumble sample may walk Live and Shorts. A pasted link can be any public Rumble video or a YouTube watch, youtu.be, or Shorts URL. The add-link button is on Downloads.

The first successful sync is a baseline: items already on the channel are listed and not queued. Later syncs queue a new public video only when `autoDownloadVideos` is on, and a new finished stream only when `autoDownloadStreams` is on. Both default to off. A livestreams fetch failure is logged and does not fail the Videos sync.

## External packages

YouTubeKit **0.4.11** from `https://github.com/alexeichhorn/YouTubeKit.git`, exact version, product `YouTubeKit` linked only to the app target. Pin revision is in `FuentesArchive.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`. `YouTubeKitPin.version` is the string `"0.4.11"`. There is no public version constant in the package.

Types that have collided with other modules are written `YouTubeKit.Stream` and `YouTubeKit.YouTube`. `YouTubeKit.SignatureSolverError` and `YouTube.ExtractionMethod.local` exist only when JavaScriptCore is available, and those uses stay inside `#if canImport(JavaScriptCore)`.
