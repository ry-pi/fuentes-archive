#!/usr/bin/env python3
"""Fail unless the IPA app and widget Mach-O files carry the app-group entitlement."""

import plistlib
import struct
import sys
import zipfile
from pathlib import Path

GROUP = "group.com.local.fuentesarchive"
KEY = "com.apple.security.application-groups"


def u32(data: bytes, offset: int, big: bool = False) -> int:
    return struct.unpack_from(">I" if big else "<I", data, offset)[0]


def entitlement_groups(data: bytes) -> list[str]:
    if len(data) < 32 or u32(data, 0) != 0xFEEDFACF:
        raise SystemExit("not a little-endian Mach-O 64 binary")
    ncmds = u32(data, 16)
    cursor = 32
    for _ in range(ncmds):
        cmd = u32(data, cursor)
        cmdsize = u32(data, cursor + 4)
        if cmd == 0x1D:
            dataoff = u32(data, cursor + 8)
            datasize = u32(data, cursor + 12)
            blob = data[dataoff : dataoff + datasize]
            if len(blob) < 12 or u32(blob, 0, True) != 0xFADE0CC0:
                raise SystemExit("code signature superblob missing")
            count = u32(blob, 8, True)
            for index in range(count):
                slot = 12 + index * 8
                kind = u32(blob, slot, True)
                offset = u32(blob, slot + 4, True)
                if kind != 5 or offset >= len(blob):
                    continue
                ent = blob[offset:]
                if len(ent) < 8 or u32(ent, 0, True) != 0xFADE7171:
                    continue
                length = u32(ent, 4, True)
                payload = ent[8:length]
                parsed = plistlib.loads(payload)
                groups = parsed.get(KEY) or []
                return [str(item) for item in groups]
        if cmdsize < 8:
            break
        cursor += cmdsize
    return []


def main() -> None:
    ipa = Path(sys.argv[1])
    wanted = {
        "Payload/FuentesArchive.app/FuentesArchive": "app",
        "Payload/FuentesArchive.app/PlugIns/FuentesArchiveWidgets.appex/FuentesArchiveWidgets": "widget",
    }
    with zipfile.ZipFile(ipa) as archive:
        for path, label in wanted.items():
            groups = entitlement_groups(archive.read(path))
            print(f"{label} entitlements groups: {groups or 'none'}")
            if GROUP not in groups:
                raise SystemExit(f"{label} is missing {KEY} {GROUP}")
    print("app and widget both declare", GROUP)


if __name__ == "__main__":
    main()
