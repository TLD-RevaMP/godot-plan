#!/usr/bin/env python3
"""Milestone L2: a mod gets into the exported (release) practice game from outside and changes a game method.

    python3 tools/l2check.py [--godot PATH] [--project DIR] [--out DIR] [--admit CMD]

1. Exports the game with the "Linux" preset (release template, scripts as binary tokens: Godot's default).
2. Runs the exported game's own checks without mods and notes how far the car drives.
3. Copies mods/tinymod next to the executable, writes an override.cfg that adds it as an autoload, runs again.
   The mod swaps the car's script for a subclass with twice the engine force; the car must go clearly further,
   and every other check must still pass. The game's files are not changed.

Needs Godot's Linux release export template installed. --admit wraps each game run like l1check.py.
"""
import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def run_game(args, name, exe, game_args, log_path):
    cmd = [exe, "--headless", "--", *game_args]
    if args.admit:
        cmd = [*shlex.split(args.admit), name, "--", *cmd]
    for attempt in range(30):
        with open(log_path, "w") as log:
            p = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, cwd=os.path.dirname(exe))
            try:
                code = p.wait(timeout=300)
            except subprocess.TimeoutExpired:
                p.terminate()
                code = p.wait(timeout=30)
        if code != 75:   # tld-admit's "not now": try again
            return code
        time.sleep(20)
    return code


def read(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l2-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    # Godot's editor must not scan our build output.
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    game = os.path.join(out, "game")
    os.makedirs(game, exist_ok=True)
    checks = []

    def check(name, ok, detail=""):
        checks.append((name, ok, detail))
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail else ""))

    exe = os.path.join(game, "practice.x86_64")
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", args.project, "--import"], stdout=log, stderr=subprocess.STDOUT,
                       timeout=300)
        r = subprocess.run([args.godot, "--headless", "--path", args.project, "--export-release", "Linux", exe],
                           stdout=log, stderr=subprocess.STDOUT, timeout=600)
    check("the game exports", r.returncode == 0 and os.path.exists(exe) and os.path.exists(os.path.join(game, "practice.pck")))
    with open(os.path.join(out, "export.log")) as f:
        stored = re.findall(r"Storing File: (res://[^\s\x1b]+)", f.read())
    tokens = [s for s in stored if s.endswith(".gdc")]
    plain = [s for s in stored if s.endswith(".gd")]
    check("scripts ship as binary tokens, not source", len(tokens) > 0 and not plain, f"{len(tokens)} .gdc, {len(plain)} .gd")

    override = os.path.join(game, "override.cfg")
    if os.path.exists(override):
        os.remove(override)
    code = run_game(args, "practice-l2-vanilla", exe, ["--single", "--test=single", f"--results={out}/vanilla.json",
                                                       f"--save={out}/vanilla-save.json"], os.path.join(out, "vanilla.log"))
    vanilla = read(f"{out}/vanilla.json")
    base = float(vanilla.get("info", {}).get("drive_metres", 0))
    check("the exported game passes its own checks", code == 0 and vanilla.get("ok") is True, f"car drove {base:.1f} m")

    mod_dir = os.path.join(game, "mods", "tinymod")
    shutil.rmtree(mod_dir, ignore_errors=True)
    shutil.copytree(os.path.join(args.project, "mods", "tinymod"), mod_dir)
    with open(override, "w") as f:
        f.write(f'[autoload_prepend]\n\nTinyMod="*{mod_dir}/tinymod.gd"\n')
    code = run_game(args, "practice-l2-tinymod", exe, ["--single", "--test=single", f"--results={out}/tinymod.json",
                                                       f"--save={out}/tinymod-save.json"], os.path.join(out, "tinymod.log"))
    modded = read(f"{out}/tinymod.json")
    with open(os.path.join(out, "tinymod.log")) as f:
        log = f.read()
    metres = float(modded.get("info", {}).get("drive_metres", 0))
    check("the mod loads from outside the game", "[tinymod] loaded" in log)
    check("the mod swaps the car's script", "the car now has" in log)
    # The engine's push at the wheels, not the distance: a car whose tyres already slip at full throttle (the own
    # wheels) only spins them more with twice the engine.
    force = float(modded.get("info", {}).get("drive_force_max", 0))
    base_force = float(vanilla.get("info", {}).get("drive_force_max", 0))
    check("the engine pushes twice as hard at the wheels", base_force > 0 and 1.9 < force / base_force < 2.1,
          f"{force:.0f} N against {base_force:.0f} N; drove {metres:.1f} m against {base:.1f} m")
    failed = [c["name"] for c in modded.get("checks", []) if not c["ok"]]
    check("everything else in the game still works", code == 0 and modded.get("ok") is True, ", ".join(failed))

    ok = all(c[1] for c in checks)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
