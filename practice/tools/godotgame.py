#!/usr/bin/env python3
"""First look at a finished Godot 4 game: which engine version, which language, how its scripts ship, whether it is
encrypted, and what in its settings matters for modding it.

    python3 tools/godotgame.py GAME_FOLDER|GAME_EXECUTABLE|GAME.pck [--json]

It reads the game's own files from outside and changes nothing. It doesn't decrypt, decompile or extract anything
(GDRE Tools does that, see notes/day-one-tools.md); everything it reports is in the game's file names, the pack's
directory, the project settings and the executable's version string. Standard library only.
Formats from Godot 4.8's source: core/io/file_access_pack.cpp (the pack, via pckls.py), core/config/project_settings.cpp
(project.binary), core/io/marshalls.cpp (values), modules/gdscript/gdscript_tokenizer_buffer.h (tokens).
"""
import argparse
import json
import mmap
import os
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pckls import read_pack  # noqa: E402

# Project settings that matter for modding and for planning RevaMP on the game.
SETTINGS = [
    "application/config/name", "application/config/version", "application/run/main_scene",
    "application/config/disable_project_settings_override", "application/config/project_settings_override",
    "application/config/features", "physics/3d/physics_engine", "physics/common/physics_ticks_per_second",
    "rendering/renderer/rendering_method", "rendering/renderer/rendering_method.mobile",
    "dotnet/project/assembly_name", "editor_plugins/enabled", "network/limits/debugger/max_chars_per_second",
    "application/config/use_custom_user_dir", "application/config/custom_user_dir_name",
    "xr/openxr/enabled", "xr/shaders/enabled", "application/run/max_fps", "display/window/vsync/vsync_mode",
]
# Plugins and libraries worth knowing about on day one, by a part of their path.
KNOWN = {
    "mod_loader": "Godot Mod Loader (a mod loader is built in)",
    "godotsteam": "GodotSteam (Steam API: lobbies, P2P, Workshop?)",
    "steam_api": "Steam API library",
    "steam_multiplayer_peer": "SteamMultiplayerPeer (Godot multiplayer over Steam)",
    "jolt": "Jolt physics (a plugin or the built-in one)",
    "openxr": "OpenXR (VR)",
    "discord": "Discord SDK",
    "fmod": "FMOD audio",
    "wwise": "Wwise audio",
    "limboai": "LimboAI (behaviour trees)",
    "terrain3d": "Terrain3D",
    "eos": "Epic Online Services",
}
VERSION_RE = re.compile(rb"\b(4\.\d{1,2}(?:\.\d{1,2})?\.(?:stable|rc\d*|beta\d*|dev\d*)\.[A-Za-z0-9_]+)(?:\.[0-9a-f]{7,})?")


def decode_value(b):
    """A project setting's value (core/io/marshalls.cpp): simple types in full, others by type and size."""
    if len(b) < 4:
        return None
    header = struct.unpack_from("<I", b)[0]
    t, wide = header & 0xFF, bool(header & (1 << 16))
    if t == 0:
        return None
    if t == 1:
        return bool(struct.unpack_from("<I", b, 4)[0])
    if t == 2:
        return struct.unpack_from("<q" if wide else "<i", b, 4)[0]
    if t == 3:
        return struct.unpack_from("<d" if wide else "<f", b, 4)[0]
    if t in (4, 21):  # String, StringName
        n = struct.unpack_from("<I", b, 4)[0]
        return b[8:8 + n].decode("utf-8", "replace").rstrip("\0")
    if t == 34:  # PackedStringArray
        n, pos, out = struct.unpack_from("<I", b, 4)[0], 8, []
        for _ in range(n):
            ln = struct.unpack_from("<I", b, pos)[0]
            out.append(b[pos + 4:pos + 4 + ln].decode("utf-8", "replace").rstrip("\0"))
            pos += 4 + ln + (-ln % 4)
        return out
    return f"<type {t}, {len(b)} bytes>"


def read_settings(data):
    """project.binary: 'ECFG', a count, then (key, value) pairs, each with its length."""
    if data[:4] != b"ECFG":
        return {}
    count, pos, out = struct.unpack_from("<I", data, 4)[0], 8, {}
    for _ in range(count):
        n = struct.unpack_from("<I", data, pos)[0]
        key = data[pos + 4:pos + 4 + n].decode("utf-8", "replace").rstrip("\0")
        pos += 4 + n
        vlen = struct.unpack_from("<I", data, pos)[0]
        out[key] = decode_value(data[pos + 4:pos + 4 + vlen])
        pos += 4 + vlen
    return out


def find_game(path):
    """The executables and the pack(s) of a game folder, or of one given file."""
    if os.path.isfile(path):
        folder, files = os.path.dirname(path) or ".", [path]
    else:
        folder = path
        files = [os.path.join(folder, f) for f in sorted(os.listdir(folder))]
        if not any(f.endswith((".pck", ".exe", ".x86_64")) for f in files):
            # A release archive often unpacks into a folder of its own (Thrive_2.0.0.0_linux_x11/): look two levels down.
            for root, dirs, fs in os.walk(folder):
                dirs[:] = sorted(d for d in dirs if not d.startswith(("data_", ".")))
                if root[len(folder):].count(os.sep) >= 2:
                    dirs[:] = []
                if any(f.endswith(".pck") for f in fs):
                    folder = root
                    files = [os.path.join(root, f) for f in sorted(fs)]
                    break
    exes = [f for f in files if os.path.isfile(f) and (f.endswith((".exe", ".x86_64", ".arm64", ".x86_32"))
                                                       or (os.access(f, os.X_OK) and not f.endswith((".sh", ".so", ".pck"))))]
    packs = [f for f in files if f.endswith(".pck")]
    return folder, exes, packs


def has_pack(path):
    try:
        read_pack(path)
        return True
    except (SystemExit, struct.error, OSError):
        return False


def engine_version(exe):
    with open(exe, "rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as m:
        found = {v.decode() for v in VERSION_RE.findall(m)}
    return sorted(found)


def file_bytes(pack_path, entry, n=None):
    with open(pack_path, "rb") as f:
        f.seek(entry["offset"])
        return f.read(entry["size"] if n is None else min(n, entry["size"]))


def look(path):
    folder, exes, packs = find_game(path)
    report = {"folder": folder, "executables": [os.path.basename(e) for e in exes], "notes": []}
    pack_path = next((p for p in packs), None) or next((e for e in exes if has_pack(e)), None)
    if pack_path is None:
        report["notes"].append("no Godot pack found: not a Godot 4 game, or its pack is somewhere this tool doesn't look")
        return report
    report["pack"] = os.path.basename(pack_path) + (" (embedded in the executable)" if pack_path in exes else "")
    info = read_pack(pack_path)
    report["pack_format"] = info["format"]
    report["made_by_godot"] = info["made_by_godot"]
    report["directory_encrypted"] = info["directory_encrypted"]
    report["file_count"] = info["file_count"]
    for e in exes:
        v = engine_version(e)
        if v:
            report.setdefault("engine_version_strings", {})[os.path.basename(e)] = v
    files = info["files"]
    paths = [e["path"] for e in files]
    report["encrypted_files"] = sum(e["encrypted"] for e in files)
    report["delta_or_removed_files"] = sum(e["delta"] or e["removed"] for e in files)

    gdc = [e for e in files if e["path"].endswith(".gdc")]
    gd = [e for e in files if e["path"].endswith(".gd")]
    cs = [p for p in paths if p.endswith(".cs")]
    token_versions = sorted({struct.unpack_from("<I", file_bytes(pack_path, e, 8), 4)[0] for e in gdc
                             if not e["encrypted"] and file_bytes(pack_path, e, 4) == b"GDSC"})
    dotnet = [d for d in os.listdir(folder) if d.startswith("data_") and os.path.isdir(os.path.join(folder, d))]
    assemblies = []
    for d in dotnet:
        for root, _, fs in os.walk(os.path.join(folder, d)):
            assemblies += [f for f in fs if f.endswith(".dll") and not f.startswith(("System.", "Microsoft.", "mscorlib",
                                                                                    "netstandard", "WindowsBase"))]
    report["scripts"] = {
        "gdscript_tokens": len(gdc), "gdscript_text": len(gd), "csharp_placeholders": len(cs),
        "token_format_versions": token_versions,
        "dotnet_folders": dotnet, "assemblies_not_from_dotnet": sorted(set(assemblies))[:40],
        "pdb_files": sum(1 for d in dotnet for _, _, fs in os.walk(os.path.join(folder, d)) for f in fs if f.endswith(".pdb")),
    }
    lang = []
    if gdc or gd:
        lang.append("GDScript")
    if cs or dotnet:
        lang.append("C#")
    report["languages"] = lang or ["unknown (encrypted names?)"]

    settings_entry = next((e for e in files if e["path"].endswith("project.binary")), None)
    if settings_entry and not settings_entry["encrypted"]:
        s = read_settings(file_bytes(pack_path, settings_entry))
        report["settings"] = {k: s[k] for k in SETTINGS if k in s}
        report["autoloads"] = {k[len("autoload/"):]: v for k, v in s.items() if k.startswith("autoload/")}
        report["input_actions"] = sorted(k[len("input/"):] for k in s if k.startswith("input/"))
        report["setting_count"] = len(s)
        if s.get("application/config/disable_project_settings_override"):
            report["notes"].append("override.cfg is switched off by the game's settings: RevaMP's way in (L2) needs another door")
    elif settings_entry:
        report["notes"].append("project.binary is encrypted")

    ext_list = next((e for e in files if e["path"].endswith("extension_list.cfg")), None)
    if ext_list and not ext_list["encrypted"]:
        report["gdextensions"] = file_bytes(pack_path, ext_list).decode("utf-8", "replace").split()
    report["addons"] = sorted({p.split("/")[3] for p in paths if p.startswith("res://addons/") and p.count("/") > 3}
                              | {p.split("/")[1] for p in paths if p.startswith("addons/") and p.count("/") > 1})
    native = [f for f in os.listdir(folder) if f.endswith((".so", ".dll", ".dylib"))]
    report["native_libraries_next_to_game"] = sorted(native)
    # Only code and libraries count: a game's Discord button picture or its assets/videos/ folder ("eos") is no plugin.
    code = [p for p in paths if p.endswith((".gd", ".gdc", ".cs", ".gdextension", ".so", ".dll", ".dylib"))]
    hay = " ".join(code + native + report.get("gdextensions", []) + report["addons"]
                   + list(report.get("autoloads", {}).values())).lower()
    report["recognised"] = sorted({v for k, v in KNOWN.items() if re.search(r"(?<![a-z])" + re.escape(k), hay)})
    cache = next((e for e in files if e["path"].endswith("global_script_class_cache.cfg")), None)
    if cache and not cache["encrypted"]:
        report["named_classes"] = len(re.findall(rb'"class": &"', file_bytes(pack_path, cache)))
    report["top_folders"] = sorted({p.replace("res://", "").split("/")[0] for p in paths})[:40]
    v = info["made_by_godot"]
    report["matching_editor"] = f"Godot {v.rsplit('.', 1)[0] if v.endswith('.0') else v}" + (" .NET" if "C#" in lang else "")
    builds = {b for vs in report.get("engine_version_strings", {}).values() for b in vs}
    custom = sorted(b for b in builds if not b.split(".")[-1] in ("official", "mono"))
    if custom:
        report["notes"].append(f"custom engine build ({', '.join(custom)}): the engine may be changed; check that "
                               "override.cfg still works, and GDRE may need --force-bytecode-version")
    if not exes:
        report["notes"].append("no executable found next to the pack: the engine version string can't be read")
    if gd and not gdc:
        report["notes"].append("scripts ship as text (no tokens): readable without GDRE; the loader reads them as text")
    if folder != (path if os.path.isdir(path) else os.path.dirname(path) or "."):
        report["notes"].append(f"the game is in a folder below the one given: {os.path.relpath(folder, path)}")
    # How RevaMP's loader gets in on this engine (checked on real games 12-20: Godot 4.2.2 ignores
    # [autoload_prepend] without a word, it came in 4.6; Logger came in 4.5; typed for-loop variables in 4.2).
    try:
        major_minor = tuple(int(x) for x in v.split(".")[:2])
    except ValueError:
        major_minor = (0, 0)
    if "GDScript" in lang:
        if major_minor >= (4, 6):
            report["loader_route"] = 'override.cfg [autoload_prepend] RevaMPLoader="*revamp/loader.gd" (first autoload)'
        else:
            report["loader_route"] = ('override.cfg [autoload] RevaMPLoader="*res://revamp/loader.gd": [autoload_prepend] '
                                      "needs Godot 4.6, so the loader starts after the game's autoloads and reloads "
                                      "their hooked scripts in place")
        if major_minor < (4, 5):
            report["notes"].append("no Logger API before Godot 4.5: RevaMP's bug reports go without the log")
        if major_minor < (4, 2) or custom:
            report["notes"].append("RevaMP's loader needs Godot 4.2 stable or later; on this engine run "
                                   "revamp/parsefind.gd with the game first (GAME --headless --script res://revamp/parsefind.gd)")
    if "C#" in lang:
        report["loader_route_csharp"] = ("the native shim: LD_PRELOAD=librevamp_shim.so on Linux, a proxy avrt.dll next to "
                                         "the .exe on Windows and Proton; Harmony from revamp/mods/lib")
    return report


def main():
    p = argparse.ArgumentParser()
    p.add_argument("game")
    p.add_argument("--json", action="store_true")
    args = p.parse_args()
    r = look(args.game)
    if args.json:
        json.dump(r, sys.stdout, indent=1)
        print()
        return 0
    for k, v in r.items():
        if k == "notes":
            continue
        if isinstance(v, dict):
            print(f"{k}:")
            for k2, v2 in v.items():
                print(f"    {k2}: {v2}")
        elif isinstance(v, list) and len(v) > 8:
            print(f"{k}: {len(v)}: {', '.join(map(str, v[:12]))}{', ...' if len(v) > 12 else ''}")
        else:
            print(f"{k}: {v}")
    for n in r["notes"]:
        print(f"NOTE: {n}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
