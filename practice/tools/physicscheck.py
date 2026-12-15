#!/usr/bin/env python3
"""Runs every practice check with a chosen physics engine.

    python3 tools/physicscheck.py --physics jolt [--wheels vehicle|own] [--checks l1,l2,l2b,l3,l4,l5,l6] [--admit CMD]

Copies the practice game (and practice-cs for l3) into build/, sets `physics/3d/physics_engine` in the copy's
project.godot ("Jolt Physics" or "DEFAULT", which is Godot Physics) and `practice/car/wheels` (Godot's VehicleWheel3D,
or the game's own WheelCollider-style wheels, scripts/wheel.gd; "engine": those with the drivetrain, scripts/drivetrain.gd), and runs each check on that copy, the way a game
built like that would be. The checks themselves are unchanged. GODOT, GODOT_MONO, DOTNET_ROOT and ADMIT are
passed through. Exit code 0 when every check passes. Standard library only.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PRACTICE = os.path.dirname(HERE)
PRACTICE_CS = os.path.join(os.path.dirname(PRACTICE), "practice-cs")
ENGINES = {"godot": "DEFAULT", "jolt": "Jolt Physics"}
CHECKS = {  # name: (project, script, extra arguments)
    "l1": (PRACTICE, "l1check.py", []),
    "l2": (PRACTICE, "l2check.py", []),
    "l2b": (PRACTICE, "l2bcheck.py", []),
    "l3": (PRACTICE_CS, "l3check.py", []),
    "l4": (PRACTICE, "l4check.py", []),
    "l5": (PRACTICE, "l5check.py", ["--no-online"]),
    "l6": (PRACTICE, "l6check.py", []),
}


def copy_project(src, dest, engine, wheels="vehicle", origin=True, template=""):
    if os.path.exists(dest):
        shutil.rmtree(dest)
    shutil.copytree(src, dest, ignore=shutil.ignore_patterns(".godot", "build", "bin", "obj", "__pycache__"))
    path = os.path.join(dest, "project.godot")
    with open(path) as f:
        text = f.read()
    text = re.sub(r'(?m)^3d/physics_engine=.*\n', "", text)
    if "[physics]\n" not in text:
        text += "\n[physics]\n"
    text = text.replace("[physics]\n", f'[physics]\n\n3d/physics_engine="{ENGINES[engine]}"\n', 1)
    text = re.sub(r'(?ms)^\[practice\]\n.*?(?=^\[|\Z)', "", text)
    # "engine": the own wheels with the drivetrain (engine, clutch, gears: scripts/drivetrain.gd).
    text += (f'\n[practice]\n\ncar/wheels="{"own" if wheels == "engine" else wheels}"\n'
             f'car/drivetrain="{"engine" if wheels == "engine" else "direct"}"\n'
             f'world/floating_origin={"true" if origin else "false"}\n')
    with open(path, "w") as f:
        f.write(text)
    if template:   # a custom release template (a double-precision build) for the exporting checks
        presets = os.path.join(dest, "export_presets.cfg")
        if os.path.exists(presets):
            with open(presets) as f:
                p = f.read()
            p = p.replace('custom_template/release=""', f'custom_template/release="{template}"')
            with open(presets, "w") as f:
                f.write(p)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--physics", choices=sorted(ENGINES), required=True)
    p.add_argument("--wheels", choices=["vehicle", "own", "engine"], default="vehicle")
    p.add_argument("--origin", choices=["on", "off"], default="on", help="the floating origin")
    p.add_argument("--template", default="", help="a custom release template, e.g. a double-precision build "
                   "(set GODOT to the matching editor)")
    p.add_argument("--checks", default=",".join(CHECKS))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    base = os.path.join(PRACTICE, "build", f"physics-{args.physics}-{args.wheels}{'' if args.origin == 'on' else '-noorigin'}"
                        f"{'-template' if args.template else ''}-{stamp}")
    os.makedirs(base)
    copies = {}
    summary = []
    for name in args.checks.split(","):
        project, script, extra = CHECKS[name]
        if project not in copies:
            copies[project] = os.path.join(base, os.path.basename(project))
            copy_project(project, copies[project], args.physics, args.wheels, args.origin == "on", args.template)
            if project == PRACTICE:   # l1 runs the project itself: it needs the class cache
                subprocess.run([os.environ.get("GODOT", "godot"), "--headless", "--path", copies[project], "--import"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300)
        tool = os.path.join(copies[project], "tools", script)
        cmd = [sys.executable, "-u", tool, "--project", copies[project], "--out", os.path.join(base, name)]
        if args.admit:
            cmd += ["--admit", args.admit]
        print(f"== {name} ({args.physics}, {args.wheels} wheels, origin {args.origin}"
              f"{', template ' + os.path.basename(args.template) if args.template else ''})", flush=True)
        code = subprocess.run(cmd + extra).returncode
        summary.append((name, code))
    print()
    for name, code in summary:
        print(f"{'PASS' if code == 0 else 'FAIL'}  {name}")
    ok = all(code == 0 for _, code in summary)
    print("ALL PASS" if ok else "SOME FAILED", "-", base)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
