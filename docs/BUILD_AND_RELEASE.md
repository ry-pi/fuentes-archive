# Build and release

## Version

`scripts/gen_xcodeproj.py` sets `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` for the app and the widget, Debug and Release. After changing those strings, run:

```bash
python3 scripts/gen_xcodeproj.py
```

`Info.plist` files use `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)`. The tree is **1.10.14 (25)**. The unsigned IPA script ad-hoc signs the app and the widget with their entitlements so SideStore can read the app group. See `docs/WIDGETS.md`. Background-task identifiers and `UIBackgroundModes` live only in `FuentesArchive/Info.plist`. The Xcode project does not also set `INFOPLIST_KEY_BGTaskSchedulerPermittedIdentifiers` or `INFOPLIST_KEY_UIBackgroundModes`, so the built plist and the source file stay the same list CI checks.

`sidestore/apps.json` needs a new `versions[0]` entry for that pair. Newest version first. `appPermissions` stays a JSON object:

```json
"appPermissions": {
  "entitlements": ["com.apple.security.application-groups"],
  "privacy": {
    "NSPhotoLibraryAddUsageDescription": "..."
  }
}
```

SideStore 0.7 rejects the older array form of `appPermissions`. `entitlements` lists `com.apple.security.application-groups` so a SideStore source can request that capability. The signed binary also declares the same key in the app and widget `.entitlements` files.

`size` in git is a placeholder (`2500000`). The publish script replaces it with the real IPA byte count on the SideStore source branch.

`downloadURL` for current releases is a versioned asset:

`https://github.com/ry-pi/fuentes-archive/releases/download/v<version>-<build>/FuentesArchive-unsigned.ipa`

The committed `versions` entries use that versioned URL. `scripts/publish_source.py` rewrites a `/releases/latest/download/` URL when one is present and that GitHub release exists, and drops entries that have no release.

## CI: Unsigned IPA

Workflow: `.github/workflows/ipa.yml`. It runs on push to `main` and `workflow_dispatch`.

| Job | Runner | Role |
| --- | --- | --- |
| `fixtures` | `ubuntu-latest` | `python3 scripts/verify_rumble.py` |
| `live` | `ubuntu-latest` | same script with `--live`, `continue-on-error: true` |
| `ipa` | `macos-15` | no `needs:`. A failed live job must not block the IPA |

`ipa` steps:

1. Select the newest `/Applications/Xcode_26*.app` if one exists.
2. Pick the first available iPhone simulator.
3. `xcodebuild test` scheme `FuentesArchive`, `CODE_SIGNING_ALLOWED=NO`.
4. `bash scripts/build-unsigned-ipa.sh` (Release, generic iOS, unsigned). The script checks the widget version matches the app.
5. `plutil -p` the built app `Info.plist`. Fail if `BGTaskSchedulerPermittedIdentifiers` lacks `com.local.fuentesarchive.refresh`, `.processing`, and `.continued`, or if `UIBackgroundModes` lacks `fetch` and `processing`.
6. Upload the IPA and `sidestore/apps.json`.
7. Publish GitHub release tag `v<version>-<build>` and a rolling `latest` tag.
8. Run `scripts/publish_source.py` and force-push the result to the `source` branch.

The SideStore source URL is:

`https://raw.githubusercontent.com/ry-pi/fuentes-archive/source/apps.json`

That branch is generated. It is not the git `main` copy of `sidestore/apps.json`. The icon URL in the source is `https://raw.githubusercontent.com/ry-pi/fuentes-archive/source/icon-1024.png`.

Linux cannot run `xcodebuild`. Fixture tests can run anywhere Python 3 is installed.

## SideStore install and App IDs

A free Apple ID can register **three** App IDs. This project uses two:

| Role | Bundle id before SideStore | Typical id after SideStore 0.7 |
| --- | --- | --- |
| App | `com.local.fuentesarchive` | `com.local.fuentesarchive.<TEAM>` |
| Widget | `com.local.fuentesarchive.widgets` | `com.local.fuentesarchive.<TEAM>.widgets` |

`<TEAM>` is the 10-character team id, for example `3RXRHWMP6P`.

SideStore also rewrites background-task identifiers by inserting the team id before the last component, for example `com.local.fuentesarchive.<TEAM>.refresh`. `BackgroundTaskIDs.identifier(withSuffix:)` selects the permitted id by suffix so register and submit use the rewritten strings. The unsigned IPA still contains the unscoped ids; CI checks those.

### App groups

Both targets’ entitlements declare:

```xml
<key>com.apple.security.application-groups</key>
<array>
  <string>group.com.local.fuentesarchive</string>
</array>
```

Both Info.plists also contain:

```xml
<key>ALTAppGroups</key>
<array>
  <string>group.com.local.fuentesarchive</string>
</array>
```

Current SideStore (`FetchProvisioningProfilesOperation.adjustedGroupIdentifier`) reads groups from the Mach-O entitlements and then appends `.<team>`, producing `group.com.local.fuentesarchive.<team>`. Older AltStore, and signers such as Impactor’s SideStore path, read `ALTAppGroups` from Info.plist and register the same team suffix. A LiveContainer+SideStore install can instead put only `group.com.SideStore.SideStore.<team>` on the profile. 1.10.10 tries the profile groups and the signed entitlements before the guessed ids, and writes the snapshot to every group whose container accepts a file. A 1.10.6 device log showed the binary still containing `group.com.local.fuentesarchive` while `embedded.mobileprovision` had **no** `com.apple.security.application-groups`. In that state every `containerURL` is nil. Reinstall after `ALTAppGroups` is present so SideStore can create the group and put it on the profile.

`UserDefaults(suiteName:)` returning non-nil is not evidence the suite is shared. The debug step only marks defaults available after `AppGroup.sharedProbe` writes a file in the container and reads it back.

Do not add a third extension. That would spend the last free App ID.

## Local unsigned build

On a Mac with Xcode 16 or newer:

```bash
python3 scripts/gen_xcodeproj.py
bash scripts/build-unsigned-ipa.sh
```

The IPA is `build/FuentesArchive-unsigned.ipa`. It is unsigned. SideStore signs it.
