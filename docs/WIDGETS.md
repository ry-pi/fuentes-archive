# Widgets and the App Group

## What the 1.10.13 IPA actually contains

The release asset `v1.10.13-24/FuentesArchive-unsigned.ipa` was downloaded and both Mach-O files were parsed.

| Binary | `LC_CODE_SIGNATURE` | Embedded app-group entitlement |
| --- | --- | --- |
| `Payload/FuentesArchive.app/FuentesArchive` | absent | none |
| `PlugIns/FuentesArchiveWidgets.appex/FuentesArchiveWidgets` | absent | none |

Neither bundle contains `embedded.mobileprovision`. The strings `group.com.local.fuentesarchive` that do appear in those binaries are ordinary Swift string constants (the fallback group id and debug text). They are not a code-signature entitlements blob. `scripts/build-unsigned-ipa.sh` built with `CODE_SIGNING_ALLOWED=NO`, so Xcode never wrote entitlements into the executable.

## What SideStore does with that

SideStore `develop`, `FetchProvisioningProfilesOperation.updateAppGroups`:

- It reads `targetAppBundle.entitlements`, which SideSign fills from the Mach-O (`SideSign/Sources/Models/AppBundle.swift`, `loadEntitlementsString` calls `MachOParser.entitlements`).
- If `com.apple.security.application-groups` is missing or empty, it logs that the App ID has no app groups and returns without registering one.
- Otherwise `adjustedGroupIdentifier` appends `.<team>`, registers `group.com.local.fuentesarchive.<team>`, and assigns that group to the App ID.
- Each extension is provisioned separately unless `useMainProfile` is on. The extension's own Mach-O entitlements are what `updateAppGroups` reads for the widget App ID.

SideSign `AppBundleSigner.signApp` (`Sources/CodeSigning/CodeSignerAPI.swift`) starts from the provisioning profile's entitlements. For every profile key that is not `application-identifier`, `com.apple.developer.team-identifier`, or `get-task-allow`, it **removes the key** when the app's own Mach-O entitlements do not contain it. It does not copy the app's group strings over the profile. The profile supplies the team-suffixed group, and the app must already declare the app-groups key or the signed binary loses it.

That is why a profile can list `group.com.SideStore.SideStore.<team>` (or any other group) while `containerURL` stays nil: the debug reader sees the profile, and iOS still refuses the container because the signed executable is not entitled to application groups.

`ALTAppGroups` in Info.plist is not what current SideStore reads. Current SideStore reads the Mach-O.

## What free-account sideload needs

A free Apple ID can use app groups. SideStore has to see the group in the app and in the widget, register `group.<declared id>.<team>`, and the resign step has to keep `com.apple.security.application-groups` because both binaries already contain that key. Other sideloaded widgets fail the same way when the extension cannot open the group (SideStore issue 1437). Apps that work read the group from the embedded profile after SideStore rewrites it, which this app already does, and they ship entitlements in the IPA.

## Fix in 1.10.14

`scripts/build-unsigned-ipa.sh` ad-hoc signs the widget appex and then the app with `codesign --sign -` and the existing entitlements files, both of which declare `group.com.local.fuentesarchive`. The runtime still tries profile groups first, including a team-suffixed group, and writes or reads every group whose container accepts a file.

CI fails if either Mach-O in the IPA lacks that entitlement (`scripts/check_ipa_entitlements.py`).

## What the simulator job proves

The `Simulator widget snapshot` job builds an ad-hoc signed simulator app, installs it with the widget appex, launches `-widgetSnapshotSelfTest`, and requires the shared `SnapshotStore` reader to read back the snapshot the app wrote. That exercises the same App Group reader the widget uses.

It does not prove SideStore's resign, the team suffix, or a free-account profile. Those happen only on the phone.

## Device test

Delete the installed app first so SideStore registers the group again from the new IPA. Install 1.10.14, open the app once, then run Settings → Debug. The widget step should show a profile group `group.com.local.fuentesarchive.<team>` and a container that accepts a file. After the widget has loaded, the report should say the app and the widget resolved the same group. If the profile still lists only `group.com.SideStore.SideStore.<team>`, SideStore did not read the new entitlements; delete and install again rather than refreshing an old install.
