#!/usr/bin/env python3
"""The practice car with its drivetrain (engine, clutch, gears, open differential: scripts/drivetrain.gd), on each
physics engine: runs `--test=drivetrain` alone, headless, and prints its checks and a table.

    python3 tools/drivetrain.py [--physics godot,jolt] [--admit CMD]

Copies the game into build/ with the own wheels and the drivetrain on (see physicscheck.py). Exit code 0 when every
run passes. Standard library only.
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
ROWS = [("idle_rpm", "idle (rpm)"), ("0_50_kmh_s", "0 to 50 km/h (s)"), ("0_100_kmh_s", "0 to 100 km/h (s)"),
        ("top_speed_kmh", "top speed in 50 s (km/h)"), ("top_gear", "in gear"), ("top_rpm", "at (rpm)"),
        ("rpm_range_while_accelerating", "engine speed while accelerating (rpm)"),
        ("worst_rpm_vs_speed", "engine speed against the car's (tyre slip), worst"), ("worst_rpm_vs_wheels", "engine speed against the driven wheels, worst"), ("downshifts_at_full_throttle", "downshifts at full throttle"),
        ("slowed_4s_from_70_kmh", "slowed in 4 s from 70 km/h (m/s)"), ("engine_braking_gear", "engine braking in"),
        ("stopped_in", "stopped in"), ("stopped_rpm", "stopped at (rpm)"), ("reverse_3s_m", "reverse, 3 s (m)"),
        ("manual_first_rpm_max", "manual first, most (rpm)"), ("manual_first_speed_kmh", "manual first, speed (km/h)"),
        ("hill_grade", "hill start grade"), ("hill_start_5s_m", "hill start, 5 s (m)"),
        ("turn_rear_spin_outer_over_inner", "turn: outer/inner rear wheel spin")]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--physics", default="godot,jolt")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    base = os.path.join(PRACTICE, "build", "drivetrain-" + time.strftime("%Y%m%d-%H%M%S"))
    os.makedirs(base)
    columns = []
    ok = True
    for engine in args.physics.split(","):
        project = os.path.join(base, engine, "practice")
        copy_project(PRACTICE, project, engine, "engine")
        subprocess.run([args.godot, "--headless", "--path", project, "--import"], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=300)
        results = os.path.join(base, engine, "drivetrain.json")
        cmd = [args.godot, "--headless", "--path", project, "--", "--single", "--test=drivetrain",
               f"--results={results}", f"--save={base}/{engine}/save.json"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-drivetrain-{engine}", "--", *cmd]
        with open(os.path.join(base, engine, "game.log"), "w") as log:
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
        print(f"== {engine}: {'PASS' if res.get('ok') and code == 0 else 'FAIL'} (exit {code})", flush=True)
        for c in res.get("checks", []):
            print(f"  {'ok  ' if c['ok'] else 'FAIL'}  {c['name']}  [{c.get('detail', '')}]", flush=True)
        ok &= bool(res.get("ok")) and code == 0
        columns.append((engine, res.get("info", {}).get("drivetrain", {})))
    print()
    print("| | " + " | ".join(n for n, _ in columns) + " |")
    print("| --- |" + " --- |" * len(columns))
    for key, label in ROWS:
        print(f"| {label} | " + " | ".join(str(h.get(key, "")) for _, h in columns) + " |")
    for name, h in columns:
        print(f"upshifts ({name}):", json.dumps(h.get("upshifts", [])))
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", base)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
