# Contributing notes

This file is how the tree is expected to change. It is not a governance policy.

## Do not

- Edit `FuentesArchive/Assets.xcassets/AppIcon.appiconset/*.png` or `sidestore/icon-1024.png` unless the icon change was requested. `scripts/make_icon.py` was removed on purpose.
- Turn `appPermissions` in `sidestore/apps.json` into an array.
- Add a third App ID or extension. A free SideStore account allows three, and this app already uses two.
- Nest `WidgetBundle` inside `WidgetBundle`. Use `GalleryWidgets().body`.
- Write a bare `[Stream]` next to `import YouTubeKit`. Use `YouTubeKit.Stream`.
- Call `YouTube.ExtractionMethod.local` or `YouTubeKit.SignatureSolverError` outside `#if canImport(JavaScriptCore)`.
- Pass `pushType:` as a typed `nil` that the compiler treats as `PushType?` in a context where `PushType` is not in scope. The Live Activity request uses `pushType: nil` on `Activity.request`.
- Assume `UserDefaults(suiteName:)` means the widget can see the value. Require `AppGroup.sharedProbe`.
- Start download tasks on a foreground `URLSession` and describe them as background-safe. Byte tasks belong on the background session `DownloadManager.session`.

## Do

- After adding a Swift file, register it in `scripts/gen_xcodeproj.py` (`APP`, `WIDGET`, or `TEST_SOURCES`) and run `python3 scripts/gen_xcodeproj.py`.
- Keep new YouTubeKit call sites qualified (`YouTubeKit.YouTube`, `YouTubeKit.Stream`).
- Bump app and widget versions together, then add `versions[0]` in `sidestore/apps.json` with the versioned `downloadURL`.
- Add an offline unit test when the behavior is a pure function (`YouTubeLink`, `QualityDefault`, `WatchMark`, `RumbleSamplePick`, `AppGroup.candidateIDs`, `BackgroundTaskIDs`).
- Run `python3 scripts/verify_rumble.py` before a parser change. Keep `scripts/rumble_parse.py` in step with the Swift parsers.
- Decode new `VideoRecord` and `Settings` keys with `decodeIfPresent` and a default so schema 1 backups still open.
- Prefer `LibraryEdit.update` when changing a `VideoRecord` inside the dictionary. `videos[id]?.field =` does not write the struct back.

## Layout

SwiftUI stays in `Views/`. Disk and transfer types stay in `Model/` and `Services/`. Code compiled into the widget must not import app-only types (`AppModel`, `LibraryStore`, `WidgetBridge`). The shared file is `FuentesArchive/Shared/ArchiveSnapshot.swift`.

## Checks that do not run here

A Linux checkout can run the Python fixtures. It cannot run `xcodebuild`. CI on `macos-15` with Xcode 26 is the compile and XCTest gate. `SWIFT_STRICT_CONCURRENCY` stays `minimal` until `DownloadManager` and `LibraryStore` are isolated. Complete checking fails the unsigned IPA build.
