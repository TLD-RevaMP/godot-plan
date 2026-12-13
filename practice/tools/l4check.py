#!/usr/bin/env python3
"""Milestone L4: a mod shares its own object over the game's multiplayer, and a joiner whose mods differ is refused.

    python3 tools/l4check.py [--godot PATH] [--project DIR] [--out DIR] [--admit CMD] [--port N]

Exports the practice game (release build, binary tokens) into three folders, each with RevaMP's loader
(mods/revamp, via override.cfg) and the beacon mod: "host", "joiner", and "other" whose beacon says version 0.2.0.
1. host + joiner run the game's own two-player checks: the join check must not get in the game's way.
2. host + joiner run the beacon test: the joiner shares a beacon and recolours it, the host asks for another colour.
3. host + other: the host refuses the joiner and says why; the game never sees that player.
Standard library only.
"""
import argparse
import json
import os
import shlex
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REFUSED = 75   # the admission command's "not now"


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l4-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    p.add_argument("--port", type=int, default=27152)
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    results = []

    def check(name, ok, detail=""):
        results.append(ok)
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail else ""))

    # Export once, then three game folders.
    base = os.path.join(out, "base")
    os.makedirs(base, exist_ok=True)
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", args.project, "--import"], stdout=log,
                       stderr=subprocess.STDOUT, timeout=300)
        r = subprocess.run([args.godot, "--headless", "--path", args.project, "--export-release", "Linux",
                            os.path.join(base, "practice.x86_64")], stdout=log, stderr=subprocess.STDOUT, timeout=600)
    check("the game exports", r.returncode == 0)
    src = os.path.join(args.project, "mods", "revamp")
    exes = {}
    for name in ("host", "joiner", "other"):
        game = os.path.join(out, name)
        os.makedirs(game, exist_ok=True)
        for f in ("practice.x86_64", "practice.pck"):
            shutil.copy2(os.path.join(base, f), game)
        loader = os.path.join(game, "revamp")
        shutil.copytree(src, loader, ignore=shutil.ignore_patterns("*.uid", "hookdemo"), dirs_exist_ok=True)
        if name == "other":
            mod = os.path.join(loader, "mods", "beacon", "mod.gd")
            with open(mod) as f:
                text = f.read().replace('const VERSION := "0.1.0"', 'const VERSION := "0.2.0"')
            with open(mod, "w") as f:
                f.write(text)
        with open(os.path.join(game, "override.cfg"), "w") as f:
            f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{loader}/loader.gd"\n')
        exes[name] = os.path.join(game, "practice.x86_64")

    def start(name, who, game_args, log):
        cmd = [exes[who], "--headless", "--", *game_args]
        if args.admit:
            cmd = [*shlex.split(args.admit), name, "--", *cmd]
        return subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, cwd=os.path.dirname(exes[who]))

    def wait(proc, timeout=300):
        try:
            return proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            proc.terminate()
            return proc.wait(timeout=30)

    def pair(tag, joiner, host_args, joiner_args):
        """Runs a host and a joiner together until the admission command lets both start. Returns their exit codes."""
        codes = (REFUSED, REFUSED)
        for _ in range(40):
            with open(os.path.join(out, f"{tag}-host.log"), "w") as hl, \
                    open(os.path.join(out, f"{tag}-joiner.log"), "w") as jl:
                host = start(f"practice-l4-{tag}-host", "host", ["--host", f"--port={args.port}", *host_args], hl)
                time.sleep(2)
                join = start(f"practice-l4-{tag}-joiner", joiner, ["--join=127.0.0.1", f"--port={args.port}", *joiner_args], jl)
                codes = (wait(host), wait(join, 120))
            if REFUSED not in codes:
                return codes
            time.sleep(15)
        return codes

    def read(path):
        try:
            with open(path) as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def failed(res, key="checks"):
        return ", ".join(s["name"] for s in res.get(key, []) if not s["ok"])

    # 1. The game's own two-player checks, with the join check in place.
    hc, jc = pair("game", "joiner", ["--test=mp", f"--results={out}/game-host.json", f"--save={out}/game-save.json"],
                  ["--test=mp", f"--results={out}/game-joiner.json"])
    h, j = read(f"{out}/game-host.json"), read(f"{out}/game-joiner.json")
    check("the game's own two-player checks pass with matching mods", hc == 0 and jc == 0 and h.get("ok") and j.get("ok"),
          failed(h) or failed(j))

    # 2. The beacon.
    hc, jc = pair("beacon", "joiner", ["--revamp-test=l4", f"--revamp-results={out}/beacon-host.json"],
                  ["--revamp-test=l4", f"--revamp-results={out}/beacon-joiner.json"])
    h, j = read(f"{out}/beacon-host.json"), read(f"{out}/beacon-joiner.json")
    for res, who in ((j, "joiner"), (h, "host")):
        for s in res.get("steps", []):
            check(f"{who}: {s['name']}", s["ok"], s.get("detail", ""))
    check("both test drivers finish", hc == 0 and jc == 0 and bool(h.get("steps")) and bool(j.get("steps")))
    check("both see the beacon in the same place", h.get("position") is not None and h.get("position") == j.get("position"),
          f"{h.get('position')} / {j.get('position')}")

    # 3. Mods that differ.
    hc, jc = pair("mismatch", "other", ["--revamp-test=l4-mismatch", f"--revamp-results={out}/mismatch-host.json"],
                  ["--revamp-test=l4-mismatch", f"--revamp-results={out}/mismatch-joiner.json"])
    h, j = read(f"{out}/mismatch-host.json"), read(f"{out}/mismatch-joiner.json")
    for res, who in ((j, "joiner with beacon 0.2.0"), (h, "host with beacon 0.1.0")):
        for s in res.get("steps", []):
            check(f"{who}: {s['name']}", s["ok"], s.get("detail", ""))
    check("the reason names the mod and both versions", "beacon is 0.1.0 here, 0.2.0 on the joiner" in str(j.get("refused", "")))

    ok = all(results)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
