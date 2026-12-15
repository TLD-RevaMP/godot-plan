#!/usr/bin/env python3
"""The practice game's long journey (`-- --test=journey`): the player flies 100 km down the road in one go, so the
terrain streams and the floating origin moves all the way; then the car and an item are used out there, and the
player jumps back to the start. Prints the checks, the 10 km checkpoints (chunks, nodes, objects, memory) and the
numbers.

    python3 tools/journey.py [--km 100] [--speed 300] [--physics godot|jolt] [--wheels vehicle|own|engine] [--admit CMD]

Copies the game into build/ with the chosen settings (see physicscheck.py). Exit code 0 when the run passes.
Standard library only.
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
    p.add_argument("--km", type=float, default=100.0)
    p.add_argument("--speed", type=float, default=300.0)
    p.add_argument("--physics", default="jolt")
    p.add_argument("--wheels", default="engine")
    p.add_argument("--park-far", type=float, default=4096.0, help="the car parks frozen this far out; 0 = never")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    base = os.path.join(PRACTICE, "build", "journey-" + time.strftime("%Y%m%d-%H%M%S"))
    project = os.path.join(base, "practice")
    copy_project(PRACTICE, project, args.physics, args.wheels)
    with open(os.path.join(project, "project.godot"), "a") as f:
        f.write(f"world/park_far={args.park_far}\n")
    subprocess.run([args.godot, "--headless", "--path", project, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, timeout=300)
    results = os.path.join(base, "journey.json")
    cmd = [args.godot, "--headless", "--path", project, "--", "--single", "--test=journey", f"--results={results}",
           f"--save={base}/save.json", f"--journey-km={args.km}", f"--journey-speed={args.speed}"]
    if args.admit:
        cmd = [*shlex.split(args.admit), "practice-journey", "--", *cmd]
    timeout = args.km * 1000.0 / args.speed * 2 + 300
    with open(os.path.join(base, "game.log"), "w") as log:
        while True:
            code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=timeout).returncode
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
    j = res.get("info", {}).get("journey", {})
    cps = j.pop("checkpoints", [])
    if cps:
        keys = ["km", "chunks", "nodes", "objects", "resources", "static_mb", "orphans", "shifts", "wall_s"]
        print()
        print("| " + " | ".join(keys) + " |")
        print("|" + " --- |" * len(keys))
        for c in cps:
            print("| " + " | ".join(str(c.get(k, "")) for k in keys) + " |")
    print()
    print(json.dumps(j, indent=1))
    ok = bool(res.get("ok")) and code == 0
    print("ALL PASS" if ok else "SOME FAILED", f"(exit {code}) -", base)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
