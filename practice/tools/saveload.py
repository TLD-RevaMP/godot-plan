#!/usr/bin/env python3
"""Saving and loading a world of many items (`-- --test=saveload`): 10,000 items beside the road, saved as JSON,
binary and zstd-compressed binary, on the main thread and on a worker thread; loaded back into a changed world each
way, all at once and a few milliseconds a frame; a position 5000 km out through each format; and a first-format save.

    python3 tools/saveload.py [--items 10000] [--physics jolt] [--wheels engine] [--admit CMD]

Copies the game into build/ (see physicscheck.py). Prints the checks and the numbers. Exit code 0 when the run
passes. Standard library only.
"""
import argparse
import json
import os
import shlex
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from physicscheck import PRACTICE, copy_project  # noqa: E402

REFUSED = 75


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--items", type=int, default=10000)
    p.add_argument("--physics", default="jolt")
    p.add_argument("--wheels", default="engine")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    base = os.path.join(PRACTICE, "build", "saveload-" + time.strftime("%Y%m%d-%H%M%S"))
    project = os.path.join(base, "practice")
    copy_project(PRACTICE, project, args.physics, args.wheels)
    subprocess.run([args.godot, "--headless", "--path", project, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, timeout=300)
    results = os.path.join(base, "saveload.json")
    cmd = [args.godot, "--headless", "--path", project, "--", "--single", "--test=saveload", f"--crowd={args.items}",
           f"--results={results}", f"--save={base}/save.json"]
    if args.admit:
        cmd = [*shlex.split(args.admit), "practice-saveload", "--", *cmd]
    with open(os.path.join(base, "game.log"), "w") as log:
        while True:
            code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=900).returncode
            if code != REFUSED:
                break
            time.sleep(20)
    try:
        with open(results) as f:
            res = json.load(f)
    except (OSError, ValueError) as e:
        res = {"ok": False, "checks": [{"name": "results", "ok": False, "detail": str(e)}], "info": {}}
    for c in res.get("checks", []):
        print(f"  {'ok  ' if c['ok'] else 'FAIL'}  {c['name']}  [{c.get('detail', '')}]", flush=True)
    print(json.dumps(res.get("info", {}).get("saveload", {}), indent=1))
    ok = bool(res.get("ok")) and code == 0
    print("ALL PASS" if ok else "SOME FAILED", f"(exit {code}) -", base)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
