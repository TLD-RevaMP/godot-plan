#!/usr/bin/env python3
"""Lists what a Godot 4 pack holds: a .pck file, or a game executable with its pack embedded.

    python3 tools/pckls.py GAME.pck|GAME.x86_64 [--extract RES_PATH OUT_FILE] [--json]

Shows the pack's header (format version, the Godot version that made it, whether its directory is encrypted) and,
when the directory is readable, every file with its size, whether it is encrypted, and what kind of file its first
bytes say it is. --extract writes one file's bytes as they are in the pack (still encrypted, if it is).
For learning what a finished game ships (notes/what-a-godot-game-ships.md); it is not a recovery tool: it doesn't
decrypt, decompile or convert anything. The format is Godot 4.8's (core/io/file_access_pack.cpp, versions 2 to 4).
Standard library only.
"""
import argparse
import json
import struct
import sys

MAGIC = 0x43504447  # "GDPC"
DIR_ENCRYPTED, REL_FILEBASE, SPARSE_BUNDLE = 1, 2, 4
FILE_ENCRYPTED, FILE_REMOVAL, FILE_DELTA = 1, 2, 4
KINDS = {  # first bytes -> what the file is
    b"GDSC": "GDScript binary tokens",
    b"RSRC": "binary resource",
    b"RSCC": "binary resource, compressed",
    b"GST2": "texture (.ctex)",
    b"ECFG": "project settings (binary)",
    b"GDPC": "a pack",
}


def find_pack(f):
    """Offset of the pack's header: at the start of a .pck, or at the end of an executable with the pack embedded."""
    f.seek(0)
    if struct.unpack("<I", f.read(4))[0] == MAGIC:
        return 0
    f.seek(-4, 2)
    if struct.unpack("<I", f.read(4))[0] == MAGIC:   # the executable ends with: pack size (64-bit), magic
        f.seek(-12, 2)
        size = struct.unpack("<Q", f.read(8))[0]
        end = f.seek(0, 2)
        start = end - 12 - size
        f.seek(start)
        if start >= 0 and struct.unpack("<I", f.read(4))[0] == MAGIC:
            return start
    raise SystemExit("no Godot pack found (or the executable keeps it in a section this tool doesn't read)")


def read_pack(path):
    with open(path, "rb") as f:
        start = find_pack(f)
        f.seek(start + 4)
        version, major, minor, patch, flags = struct.unpack("<5I", f.read(20))
        file_base = struct.unpack("<Q", f.read(8))[0]
        if version >= 3 or flags & REL_FILEBASE:
            file_base += start
        info = {"pack_offset": start, "format": version, "made_by_godot": f"{major}.{minor}.{patch}",
                "directory_encrypted": bool(flags & DIR_ENCRYPTED), "sparse_bundle": bool(flags & SPARSE_BUNDLE),
                "files": []}
        if version >= 3:
            dir_offset = struct.unpack("<Q", f.read(8))[0] + start
            f.seek(dir_offset)
        else:
            f.read(64)   # reserved
        count = struct.unpack("<I", f.read(4))[0]
        info["file_count"] = count
        if flags & DIR_ENCRYPTED:
            return info   # names, sizes and places are behind the key
        for _ in range(count):
            n = struct.unpack("<I", f.read(4))[0]
            name = f.read(n).rstrip(b"\0").decode("utf-8", "replace")
            ofs, size = struct.unpack("<QQ", f.read(16))
            f.read(16)   # md5
            fflags = struct.unpack("<I", f.read(4))[0]
            info["files"].append({"path": name, "offset": file_base + ofs, "size": size,
                                  "encrypted": bool(fflags & FILE_ENCRYPTED), "removed": bool(fflags & FILE_REMOVAL),
                                  "delta": bool(fflags & FILE_DELTA)})
        for e in info["files"]:
            f.seek(e["offset"])
            head = f.read(4)
            e["kind"] = "encrypted" if e["encrypted"] else KINDS.get(head, "text" if _texty(f, e) else "other")
    return info


def _texty(f, e):
    f.seek(e["offset"])
    data = f.read(min(e["size"], 256))
    try:
        data.decode("utf-8")
        return all(c >= 9 for c in data)
    except UnicodeDecodeError:
        return False


def main():
    p = argparse.ArgumentParser()
    p.add_argument("pack")
    p.add_argument("--extract", nargs=2, metavar=("RES_PATH", "OUT_FILE"))
    p.add_argument("--json", action="store_true")
    args = p.parse_args()
    info = read_pack(args.pack)
    if args.extract:
        e = next((e for e in info["files"] if e["path"] == args.extract[0]), None)
        if e is None:
            raise SystemExit(f"{args.extract[0]}: not in the pack (or its directory is encrypted)")
        with open(args.pack, "rb") as f, open(args.extract[1], "wb") as out:
            f.seek(e["offset"])
            out.write(f.read(e["size"]))
        return 0
    if args.json:
        json.dump(info, sys.stdout, indent=1)
        return 0
    print(f"pack at byte {info['pack_offset']}, format {info['format']}, made by Godot {info['made_by_godot']}, "
          f"{info['file_count']} files, directory {'ENCRYPTED' if info['directory_encrypted'] else 'readable'}")
    for e in info["files"]:
        print(f"{e['size']:>10}  {e['kind']:<28}  {e['path']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
