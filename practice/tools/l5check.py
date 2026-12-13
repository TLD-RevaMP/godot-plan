#!/usr/bin/env python3
"""Milestone L5: RevaMP's bug report bundle and installing mods from a catalog, on the practice game.

    python3 tools/l5check.py [--godot PATH] [--project DIR] [--out DIR] [--admit CMD] [--port N] [--no-online]

Exports the practice game (release build, binary tokens) with RevaMP's loader (mods/revamp, via override.cfg), the
worldnow mod and the test driver (mods/l5test), but without beacon: beacon comes from the catalog. A local web server
serves a test catalog and its downloads; approved.txt next to the loader approves some of them. Then:
1. bug: the driver plays a little and takes a report the way a player does; this script reads the zip.
2. catalog1: the browser installs beacon 0.1.0; ten bad entries are each refused for their own reason.
3. catalog2: beacon 0.1.0 loads; a bad update is refused and leaves it whole; 0.2.0 installs.
4. catalog3: beacon 0.2.0 loads.
5. online (unless --no-online): RevaMP's real catalog on GitHub has nothing for this game; one real release asset
   downloads over HTTPS through GitHub's redirect, with the catalog's size and its DLL's hash.
Standard library only.
"""
import argparse
import functools
import glob
import hashlib
import http.server
import io
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REFUSED = 75   # the admission command's "not now"


def zip_of(files):
    """files: list of (name, bytes) in order. Names are written as given, '..' included."""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in files:
            z.writestr(zipfile.ZipInfo(name, (2026, 12, 13, 0, 0, 0)), data, zipfile.ZIP_DEFLATED)
    return buf.getvalue()


def zipfile_items(data):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        return [(n, z.read(n)) for n in z.namelist()]


def simple(mod_id, version, comment="a"):
    return f'extends RefCounted\n# {comment}\nconst VERSION := "{version}"\n'.encode()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l5-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    p.add_argument("--port", type=int, default=27160)
    p.add_argument("--no-online", action="store_true")
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    results = []

    def check(name, ok, detail=""):
        results.append(bool(ok))
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail != "" else ""), flush=True)

    # --- the game ---------------------------------------------------------------------------------------------------
    game = os.path.join(out, "game")
    os.makedirs(game, exist_ok=True)
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", args.project, "--import"], stdout=log,
                       stderr=subprocess.STDOUT, timeout=300)
        r = subprocess.run([args.godot, "--headless", "--path", args.project, "--export-release", "Linux",
                            os.path.join(game, "practice.x86_64")], stdout=log, stderr=subprocess.STDOUT, timeout=600)
    check("the game exports", r.returncode == 0)
    loader = os.path.join(game, "revamp")
    shutil.copytree(os.path.join(args.project, "mods", "revamp"), loader,
                    ignore=shutil.ignore_patterns("*.uid", "hookdemo", "beacon"))
    shutil.copytree(os.path.join(args.project, "mods", "l5test"), os.path.join(loader, "mods", "l5test"),
                    ignore=shutil.ignore_patterns("*.uid"))
    mods_dir = os.path.join(loader, "mods")
    with open(os.path.join(game, "override.cfg"), "w") as f:
        # Script lines for errors in a release build (see the notes).
        f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{loader}/loader.gd"\n\n'
                '[debug]\n\nsettings/gdscript/always_track_call_stacks=true\n')
    exe = os.path.join(game, "practice.x86_64")

    # --- the catalog and its downloads -------------------------------------------------------------------------------
    served = os.path.join(out, "served")
    os.makedirs(served, exist_ok=True)
    base = f"http://127.0.0.1:{args.port}/"
    beacon_src = os.path.join(args.project, "mods", "revamp", "mods", "beacon")
    beacon_files = sorted(f for f in os.listdir(beacon_src) if f.endswith(".gd"))

    def beacon_zip(version):
        files = []
        for f in beacon_files:
            with open(os.path.join(beacon_src, f), "rb") as fh:
                data = fh.read()
            if f == "mod.gd":
                data = data.replace(b'const VERSION := "0.1.0"', f'const VERSION := "{version}"'.encode())
            files.append((f"beacon/{f}", data))
        return zip_of(files)

    downloads = {   # file name -> bytes
        "beacon-0.1.0.zip": beacon_zip("0.1.0"),
        "beacon-0.2.0.zip": beacon_zip("0.2.0"),
        # A broken update: says 0.2.0 inside (with a note so its bytes differ from 0.2.0's).
        "beacon-0.3.0.zip": zip_of([*zipfile_items(beacon_zip("0.2.0")), ("beacon/NOTE.txt", b"a broken update\n")]),
        "unapproved-1.0.0.zip": zip_of([("unapproved/mod.gd", simple("unapproved", "1.0.0"))]),
        "badhash-1.0.0.zip": zip_of([("badhash/mod.gd", simple("badhash", "1.0.0", "b"))]),
        "evil-1.0.0.zip": zip_of([("evil/mod.gd", simple("evil", "1.0.0")), ("evil/../../../escape.gd", b"# out\n")]),
        "outside-1.0.0.zip": zip_of([("outside/mod.gd", simple("outside", "1.0.0")), ("other/mod.gd", b"# out\n")]),
        "badtype-1.0.0.zip": zip_of([("badtype/mod.gd", simple("badtype", "1.0.0")), ("badtype/lib.so", b"\x7fELF")]),
        "liar-1.0.0.zip": zip_of([("liar/mod.gd", simple("liar", "0.9.0"))]),
        "bomb-1.0.0.zip": zip_of([("bomb/mod.gd", simple("bomb", "1.0.0")), ("bomb/zeros.txt", b"0" * (9 << 20))]),
        "toobig-1.0.0.zip": zip_of([("toobig/mod.gd", simple("toobig", "1.0.0"))]),
        "sizelie-1.0.0.zip": zip_of([("sizelie/mod.gd", simple("sizelie", "1.0.0"))]),
    }
    for name, data in downloads.items():
        with open(os.path.join(served, name), "wb") as f:
            f.write(data)
    sha = {name: hashlib.sha256(data).hexdigest() for name, data in downloads.items()}
    decoy = hashlib.sha256(zip_of([("badhash/mod.gd", simple("badhash", "1.0.0", "a"))])).hexdigest()

    def version(name, mod_id, ver, **over):
        v = {"version": ver, "url": base + name, "sha256": sha.get(name, "0" * 64), "size": len(downloads.get(name, b"x")),
             "revamp": "0.1.0"}
        v.update(over)
        return v

    def mod(mod_id, versions, game_name="practice"):
        m = {"id": mod_id, "name": mod_id.title(), "author": "test", "description": f"L5 test entry {mod_id}",
             "source": "https://github.com/TLD-RevaMP/godot-plan", "versions": versions}
        if game_name:
            m["game"] = game_name
        return m

    others = [
        mod("unapproved", [version("unapproved-1.0.0.zip", "unapproved", "1.0.0", revamp="0.2.0")]),
        mod("badhash", [version("badhash-1.0.0.zip", "badhash", "1.0.0", sha256=decoy)]),
        mod("evil", [version("evil-1.0.0.zip", "evil", "1.0.0")]),
        mod("outside", [version("outside-1.0.0.zip", "outside", "1.0.0")]),
        mod("badtype", [version("badtype-1.0.0.zip", "badtype", "1.0.0")]),
        mod("liar", [version("liar-1.0.0.zip", "liar", "1.0.0")]),
        mod("bomb", [version("bomb-1.0.0.zip", "bomb", "1.0.0")]),
        mod("toobig", [version("toobig-1.0.0.zip", "toobig", "1.0.0", size=9 << 20)]),
        mod("sizelie", [version("sizelie-1.0.0.zip", "sizelie", "1.0.0", size=len(downloads["sizelie-1.0.0.zip"]) - 10)]),
        mod("badurl", [version("x.zip", "badurl", "1.0.0", url="https://example.com/badurl-1.0.0.zip")]),
        mod("tldrevamp.headunit", [version("x.zip", "tldrevamp.headunit", "0.4.0")], game_name=None),   # a Unity entry
        mod("someone.godotmod", [version("x.zip", "someone.godotmod", "1.0.0")], game_name="godot"),
    ]
    expected_reasons = {
        "unapproved": "Not approved in this RevaMP version. Needs RevaMP 0.2.0.",
        "badhash": "hash differs from the approved catalog file",
        "evil": "Unsafe archive path.",
        "outside": "A file outside the mod's folder: other/mod.gd",
        "badtype": "A file type mods may not have: lib.so",
        "liar": "The mod says it is 0.9.0, the catalog says 1.0.0.",
        "bomb": "Archive uncompressed size exceeds the limit.",
        "toobig": "Download exceeds the size limit.",
        "sizelie": "Download exceeds the size limit.",
    }
    approved = [
        (sha["beacon-0.1.0.zip"], "beacon", "0.1.0"), (sha["beacon-0.2.0.zip"], "beacon", "0.2.0"),
        (sha["beacon-0.3.0.zip"], "beacon", "0.3.0"), (decoy, "badhash", "1.0.0"),
        (sha["evil-1.0.0.zip"], "evil", "1.0.0"), (sha["outside-1.0.0.zip"], "outside", "1.0.0"),
        (sha["badtype-1.0.0.zip"], "badtype", "1.0.0"), (sha["liar-1.0.0.zip"], "liar", "1.0.0"),
        (sha["bomb-1.0.0.zip"], "bomb", "1.0.0"), (sha["toobig-1.0.0.zip"], "toobig", "1.0.0"),
        (sha["sizelie-1.0.0.zip"], "sizelie", "1.0.0"),
    ]
    with open(os.path.join(loader, "approved.txt"), "w") as f:
        f.write("# L5 test: <sha256> <id> <version>\n" + "".join(f"{h} {i} {v}\n" for h, i, v in approved))

    def write_catalog(beacon_versions):
        catalog = {"format": 1, "mods": [mod("beacon", beacon_versions), *others]}
        with open(os.path.join(served, "catalog.json"), "w") as f:
            json.dump(catalog, f, indent=1)

    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *a):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), functools.partial(Quiet, directory=served))
    threading.Thread(target=server.serve_forever, daemon=True).start()

    # --- running the game -------------------------------------------------------------------------------------------
    def run(phase, timeout=180):
        res_path = os.path.join(out, f"{phase}.json")
        cmd = [exe, "--headless", "--", "--single", f"--save={out}/save-{phase}.json", f"--revamp-test=l5-{phase}",
               f"--revamp-results={res_path}", f"--revamp-catalog={base}catalog.json", f"--revamp-catalog-test={base}"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-l5-{phase}", "--", *cmd]
        code = REFUSED
        for _ in range(40):
            with open(os.path.join(out, f"{phase}.log"), "w") as log:
                proc = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, cwd=game)
                try:
                    code = proc.wait(timeout=timeout)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    code = proc.wait(timeout=30)
            if code != REFUSED:
                break
            time.sleep(15)
        try:
            with open(res_path) as f:
                return code, json.load(f)
        except (OSError, ValueError):
            return code, {}

    def game_log(phase):
        with open(os.path.join(out, f"{phase}.log"), errors="replace") as f:
            return f.read()

    write_catalog([version("beacon-0.1.0.zip", "beacon", "0.1.0")])

    # 1. The bug report.
    code, res = run("bug")
    check("bug: the driver finishes", code == 0 and res.get("phase") == "bug" and not res.get("timeout"), res.get("error", code))
    check("bug: Ctrl+Insert opens the note box", res.get("box_opened") is True)
    check("bug: Enter saves the report and closes the box", res.get("box_closed") is True and bool(res.get("bundle")))
    check("bug: Escape closes the box without a report",
          res.get("escape_closes") is True and res.get("bundle_after_escape") == res.get("bundle"))
    zips = glob.glob(os.path.join(loader, "bugs", "RevaMP-bug-*.zip"))
    check("bug: one bundle, next to the loader", len(zips) == 1, [os.path.basename(z) for z in zips])
    m = re.search(r"bug report saved in ([0-9.]+) ms", game_log("bug"))
    if zips:
        z = zipfile.ZipFile(zips[0])
        names = set(z.namelist())
        files = {n: z.read(n) for n in names}
        text = {n: d.decode("utf-8", "replace") for n, d in files.items()}
        check("bug: the bundle's files", {"REPORT.md", "mods.json", "log.txt", "errors.json", "inputs.json", "bodies.json",
                                          "mp.json", "world/now.json"} <= names, sorted(names))
        report = text.get("REPORT.md", "")
        check("bug: REPORT.md has the note, the game, Godot, RevaMP and the role",
              all(s in report for s in ("the car drove into the sky", "TLD Practice 0.1.0", "| Godot | 4.8", "| RevaMP | 0.1.0",
                                        "| Role | solo")))
        mods_json = json.loads(text.get("mods.json", "{}"))
        check("bug: mods.json lists the mods with versions and hashes",
              {m["name"] for m in mods_json.get("mods", [])} == {"worldnow", "l5test"} and
              all(len(m.get("hash", "")) == 64 for m in mods_json.get("mods", [])))
        log = text.get("log.txt", "")
        check("bug: the log starts with the loader's own first lines", "[revamp] mods:" in log)
        check("bug: the log has the game's lines after that", "l5 probe: user data in <user-data>, home <home>" in log,
              [l for l in log.splitlines() if "l5 probe" in l][:1])
        home, user = os.environ.get("HOME", ""), os.environ.get("USER", "")
        leaks = [n for n, t in text.items() if (home and home in t) or (user and re.search(rf"(?<![A-Za-z0-9]){re.escape(user)}(?![A-Za-z0-9])", t))]
        check("bug: no file has the home folder or the user name", not leaks, leaks)
        errors = json.loads(text.get("errors.json", "{}")).get("errors", [])
        probe = [e for e in errors if "l5 probe: a test error" in e.get("text", "")]
        check("bug: errors.json has the error with its script and line",
              bool(probe) and bool(probe[0].get("stack")) and re.search(r"l5_test\.gd:\d+ _bug", probe[0]["stack"][0]),
              probe[0].get("stack") if probe else [e.get("text") for e in errors][:5])
        rows = json.loads(text.get("inputs.json", "{}")).get("rows", [])
        fwd = [r for r in rows if r[2] == "forward"]
        held = fwd[1][0] - fwd[0][0] if len(fwd) >= 2 and fwd[0][3] == 1.0 and fwd[1][3] == 0.0 else -1
        check("bug: the recorder has forward pressed for about a second", 45 <= held <= 80, f"{held} physics frames")
        check("bug: the recorder has the camera once a second", len([r for r in rows if r[2] == "@camera"]) >= 2)
        bodies = json.loads(text.get("bodies.json", "{}")).get("bodies", [])
        car = [b for b in bodies if b["path"] == res.get("car_path")]
        player = [b for b in bodies if b["path"] == res.get("player_path")]
        check("bug: bodies.json has the car near the camera, with its four wheels",
              bool(car) and car[0]["class"] == "VehicleBody3D" and len(car[0].get("wheels", [])) == 4 and
              all("contact" in w and "rpm" in w for w in car[0]["wheels"]), car[0]["distance"] if car else [b["path"] for b in bodies])
        check("bug: bodies.json has the player", bool(player) and player[0]["class"] == "CharacterBody3D")
        mp = json.loads(text.get("mp.json", "{}"))
        check("bug: mp.json says solo", mp.get("online") is False)
        world = json.loads(text.get("world/now.json", "{}"))
        check("bug: a mod's own part: the world as saved at report time", world.get("seed") == 1017 and "car" in world)
        check("bug: how long the report took", m is not None, f"{m.group(1)} ms" if m else "")

    # 2. Installing from the catalog.
    code, res = run("catalog1")
    check("catalog1: the driver finishes", code == 0 and res.get("phase") == "catalog1" and not res.get("timeout"), code)
    check("catalog1: only this game's entries are listed, the bad URL is not",
          res.get("listed") == ["beacon", *[k for k in expected_reasons]], res.get("listed"))
    check("catalog1: entries for other games are counted, not listed", res.get("other_games") == 2, res.get("other_games"))
    rows = res.get("rows_before", {})
    check("catalog1: the browser offers beacon and greys out the unapproved one",
          rows.get("beacon") == ["Install", False] and rows.get("unapproved") == ["Install", True], rows)
    check("catalog1: beacon's Install button installs it", res.get("rows_after", {}).get("beacon") == ["Installed", True],
          res.get("status"))
    for mod_id, want in expected_reasons.items():
        got = res.get("reasons", {}).get(mod_id, "(not tried)")
        check(f"catalog1: {mod_id} refused", want in got, got)
    check("catalog1: installed now: beacon 0.1.0 and the two mods it came with",
          res.get("installed") == {"beacon": "0.1.0", "l5test": "0.1.0", "worldnow": "0.1.0"}, res.get("installed"))
    escaped = [p for p in glob.glob(os.path.join(out, "**", "escape.gd"), recursive=True)]
    check("catalog1: nothing written outside the mods folder or left half-installed",
          not escaped and sorted(os.listdir(mods_dir)) == ["beacon", "l5test", "worldnow"], escaped or sorted(os.listdir(mods_dir)))

    # 3. An update: one refused, one installed.
    write_catalog([version("beacon-0.3.0.zip", "beacon", "0.3.0"), version("beacon-0.2.0.zip", "beacon", "0.2.0")])
    code, res = run("catalog2")
    check("catalog2: the driver finishes", code == 0 and res.get("phase") == "catalog2" and not res.get("timeout"), code)
    check("catalog2: beacon 0.1.0 is loaded at start", "beacon 0.1.0" in res.get("loaded", []), res.get("loaded"))
    check("catalog2: the browser offers an update", res.get("rows_before", {}).get("beacon") == ["Update", False],
          res.get("rows_before"))
    check("catalog2: a broken update is refused", "The mod says it is 0.2.0, the catalog says 0.3.0." in res.get("status", ""),
          res.get("status"))
    check("catalog2: ...and leaves 0.1.0 whole", res.get("installed_after_refusal", {}).get("beacon") == "0.1.0")
    check("catalog2: 0.2.0 installs over it", res.get("direct") == "" and res.get("installed", {}).get("beacon") == "0.2.0",
          res.get("direct"))
    check("catalog2: no half-installed or old copies left", res.get("leftovers") == [], res.get("leftovers"))

    # 4. The update loads.
    code, res = run("catalog3")
    check("catalog3: beacon 0.2.0 is loaded at start", code == 0 and "beacon 0.2.0" in res.get("loaded", []), res.get("loaded"))
    with zipfile.ZipFile(io.BytesIO(downloads["beacon-0.2.0.zip"])) as z:
        same = all(open(os.path.join(mods_dir, n), "rb").read() == z.read(n) for n in z.namelist())
    check("catalog3: its files are the download's", same)

    # 5. The real catalog and a real release asset.
    if not args.no_online:
        code, res = run("online")
        check("online: RevaMP's real catalog reads", code == 0 and res.get("fetch") == "", res.get("fetch", code))
        check("online: nothing in it is for this game; every entry counted as another game's",
              res.get("for_this_game") == 0 and res.get("other_games", 0) >= 1, res.get("other_games"))
        check("online: its first entry is refused as the Unity beta's", str(res.get("refusal", "")).startswith("For unity-beta"),
              res.get("refusal"))
        check("online: its download address passes the GitHub release rule", res.get("url_allowed") is True, res.get("asset"))
        check("online: the release asset downloads over HTTPS through GitHub's redirect", res.get("download") == "",
              f"{res.get('download')} {res.get('download_ms')} ms")
        check("online: the download is the catalog's size, the DLL in it has the catalog's hash",
              res.get("size_matches") is True and res.get("dll_hash_matches") is True)

    server.shutdown()
    ok = all(results)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
