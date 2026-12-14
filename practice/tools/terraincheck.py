#!/usr/bin/env python3
"""Runs the practice game's terrain test (`-- --test=terrain`) alone, headless, and prints its numbers.

    python3 tools/terraincheck.py [--godot PATH] [--project DIR] [--runs N] [--compare OLD.json ...] [--admit CMD]

A probe (a terrain centre, like a player) flies along the road at 50 m/s for 25 s, then jumps 5 km; the game counts
the steps without ground under it and times each frame and the terrain's share of it. --compare puts the numbers of
earlier runs (their results files) beside this one. Exit code 0 when every run passes its checks. Standard library
only.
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
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "terrain-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--runs", type=int, default=1)
    p.add_argument("--compare", nargs="*", default=[])
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    os.makedirs(args.out, exist_ok=True)
    columns = []
    for f in args.compare:
        with open(f) as fh:
            columns.append((os.path.basename(os.path.dirname(f)) or f, json.load(fh)["info"].get("terrain", {})))
    ok = True
    for n in range(args.runs):
        results = os.path.join(args.out, f"run{n + 1}.json")
        cmd = [args.godot, "--headless", "--path", args.project, "--", "--single", "--test=terrain",
               f"--results={results}", f"--save={args.out}/save.json"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-terrain-{n + 1}", "--", *cmd]
        with open(os.path.join(args.out, f"run{n + 1}.log"), "w") as log:
            while True:
                code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=300).returncode
                if code != REFUSED:
                    break
                time.sleep(20)
        try:
            with open(results) as f:
                res = json.load(f)
        except (OSError, ValueError) as e:
            res = {"ok": False, "checks": [{"name": "results", "ok": False, "detail": str(e)}], "info": {}}
        print(f"== run {n + 1}: {'PASS' if res.get('ok') and code == 0 else 'FAIL'} (exit {code})", flush=True)
        for c in res.get("checks", []):
            print(f"  {'ok  ' if c['ok'] else 'FAIL'}  {c['name']}  [{c.get('detail', '')}]", flush=True)
        ok &= bool(res.get("ok")) and code == 0
        columns.append((f"run {n + 1}", res.get("info", {}).get("terrain", {})))
    keys = []
    for _, c in columns:
        keys += [k for k in c if k not in keys]
    print()
    print("| | " + " | ".join(n for n, _ in columns) + " |")
    print("| --- |" + " --- |" * len(columns))
    for k in keys:
        print(f"| {k} | " + " | ".join(str(c.get(k, "")) for _, c in columns) + " |")
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", args.out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
