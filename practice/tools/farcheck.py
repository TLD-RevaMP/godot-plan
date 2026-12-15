#!/usr/bin/env python3
"""Runs the practice game's far-from-the-origin test (`-- --test=far`) alone, headless, and prints its numbers.

    python3 tools/farcheck.py [--godot PATH] [--project DIR] [--out DIR] [--admit CMD]

At distances from 20 m to 5000 km down the road (world coordinates), the game measures how finely a position can
change there, the parked car's and the standing player's jitter, an item's drop, looking at it, a 3 s drive and
braking. One column per distance. Exit code 0 when the run passes its checks. Standard library only.
"""
import argparse
import json
import os
import shlex
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REFUSED = 75


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "far-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    p.add_argument("--game-args", default="", help="more arguments for the game, after --")
    p.add_argument("--origin", choices=["on", "off"], default="on",
                   help="off: runs a copy of the game with the floating origin off")
    args = p.parse_args()
    args.out = os.path.abspath(args.out)   # the game resolves a relative path against its project, not here
    os.makedirs(args.out, exist_ok=True)
    if args.origin == "off":
        sys.path.insert(0, HERE)
        from physicscheck import copy_project
        copy = os.path.join(args.out, "practice")
        copy_project(args.project, copy, "godot", "vehicle", origin=False)
        subprocess.run([args.godot, "--headless", "--path", copy, "--import"], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=300)
        args.project = copy
    results = os.path.join(args.out, "far.json")
    cmd = [args.godot, "--headless", "--path", args.project, "--", "--single", "--test=far", f"--results={results}",
           f"--save={args.out}/save.json", *shlex.split(args.game_args)]
    if args.admit:
        cmd = [*shlex.split(args.admit), "practice-far", "--", *cmd]
    with open(os.path.join(args.out, "game.log"), "w") as log:
        while True:
            code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=600).returncode
            if code != REFUSED:
                break
            time.sleep(20)
    try:
        with open(results) as f:
            res = json.load(f)
    except (OSError, ValueError) as e:
        res = {"ok": False, "checks": [{"name": "results", "ok": False, "detail": str(e)}], "info": {}}
    print(f"== far: {'PASS' if res.get('ok') and code == 0 else 'FAIL'} (exit {code})")
    for c in res.get("checks", []):
        print(f"  {'ok  ' if c['ok'] else 'FAIL'}  {c['name']}  [{c.get('detail', '')}]")
    far = res.get("info", {}).get("far", {})
    cols = sorted(far, key=float)
    keys = []
    for c in cols:
        keys += [k for k in far[c] if k not in keys]
    print()
    print("| | " + " | ".join(f"{float(c) / 1000:g} km" for c in cols) + " |")
    print("| --- |" + " --- |" * len(cols))
    for k in keys:
        print(f"| {k} | " + " | ".join(str(far[c].get(k, "")) for c in cols) + " |")
    ok = bool(res.get("ok")) and code == 0
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", args.out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
