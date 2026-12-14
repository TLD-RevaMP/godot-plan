#!/usr/bin/env python3
"""Measures the practice car's handling for each kind of wheel and each physics engine, and prints a table.

    python3 tools/handling.py [--wheels vehicle,own] [--physics godot,jolt] [--admit CMD]

For each pair, copies the game into build/ with those settings (see physicscheck.py) and runs `--test=handling`
alone, headless: settling, full throttle for 4 s, braking, a 3 s turn, and parking with the brake on the steepest
bit of road. Exit code 0 when every run passes its checks. Standard library only.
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
ROWS = [("settle_s", "settles (s)"), ("ride_height", "ride height (m)"),
        ("standing_velocity_reads", "linear_velocity standing still (m/s)"), ("accel_4s_m", "4 s full throttle (m)"),
        ("accel_4s_speed", "speed after 4 s (m/s)"), ("to_20_ms_s", "0 to 20 m/s (s)"), ("brake_m", "braking distance (m)"),
        ("brake_from", "braking from (m/s)"), ("brake_s", "braking time (s)"), ("turn_3s_deg", "3 s full lock at 10 m/s (deg)"),
        ("turn_end_speed", "speed after the turn (m/s)"), ("turn_max_lean_deg", "most body roll in the turn (deg)"),
        ("park_grade", "parking grade"), ("park_creep_10s_m", "parked creep in 10 s (m)")]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--wheels", default="vehicle,own")
    p.add_argument("--physics", default="godot,jolt")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    base = os.path.join(PRACTICE, "build", "handling-" + time.strftime("%Y%m%d-%H%M%S"))
    os.makedirs(base)
    columns = []
    ok = True
    for wheels in args.wheels.split(","):
        for engine in args.physics.split(","):
            name = f"{wheels}-{engine}"
            project = os.path.join(base, name, "practice")
            copy_project(PRACTICE, project, engine, wheels)
            subprocess.run([args.godot, "--headless", "--path", project, "--import"], stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=300)
            results = os.path.join(base, name, "handling.json")
            cmd = [args.godot, "--headless", "--path", project, "--", "--single", "--test=handling",
                   f"--results={results}", f"--save={base}/{name}/save.json"]
            if args.admit:
                cmd = [*shlex.split(args.admit), f"practice-handling-{name}", "--", *cmd]
            with open(os.path.join(base, name, "game.log"), "w") as log:
                while True:
                    code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=400).returncode
                    if code != REFUSED:
                        break
                    time.sleep(20)
            try:
                with open(results) as f:
                    res = json.load(f)
            except (OSError, ValueError) as e:
                res = {"ok": False, "checks": [{"name": "results", "ok": False, "detail": str(e)}], "info": {}}
            print(f"== {name}: {'PASS' if res.get('ok') and code == 0 else 'FAIL'} (exit {code})", flush=True)
            for c in res.get("checks", []):
                print(f"  {'ok  ' if c['ok'] else 'FAIL'}  {c['name']}  [{c.get('detail', '')}]", flush=True)
            ok &= bool(res.get("ok")) and code == 0
            columns.append((name, res.get("info", {}).get("handling", {})))
    print()
    print("| | " + " | ".join(n for n, _ in columns) + " |")
    print("| --- |" + " --- |" * len(columns))
    for key, label in ROWS:
        print(f"| {label} | " + " | ".join(str(h.get(key, "")) for _, h in columns) + " |")
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", base)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
