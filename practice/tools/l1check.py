#!/usr/bin/env python3
"""Runs the practice game's milestone L1 checks headless: one game alone, then a host and a joiner together.

    python3 tools/l1check.py [--godot PATH] [--project DIR] [--out DIR] [--port N] [--admit CMD] [--only single|mp|shot]

--admit wraps each game in an admission command (for example the test bench's `tld-admit run --profile test --name`,
to which the script appends a name and `--`). Without it the games start directly. Exit code 0 when every check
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
REFUSED = 75   # tld-admit's "not now"


def start(args, name, game_args, log, headless=True):
    cmd = [args.godot, *(["--headless"] if headless else []), "--path", args.project, "--", *game_args]
    if args.admit:
        cmd = [*shlex.split(args.admit), name, "--", *cmd]
    return subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)


def read(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        return {"ok": False, "checks": [{"name": "results file", "ok": False, "detail": f"{path}: {e}"}]}


def show(title, res, code):
    print(f"== {title}: {'PASS' if res.get('ok') and code == 0 else 'FAIL'} (exit {code})")
    for c in res.get("checks", []):
        print(f"  {'ok  ' if c['ok'] else 'FAIL'}  {c['name']}" + (f"  [{c['detail']}]" if c.get("detail") else ""))
    if res.get("info"):
        print("  info:", json.dumps(res["info"]))
    return bool(res.get("ok")) and code == 0


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l1-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--port", type=int, default=27150)
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    p.add_argument("--only", choices=["single", "mp", "shot"], default=None,
                   help="shot: one picture with a real renderer (needs DISPLAY); not part of the default run")
    args = p.parse_args()
    os.makedirs(args.out, exist_ok=True)
    out = args.out
    all_ok = True

    if args.only == "shot":
        with open(os.path.join(out, "shot.log"), "w") as log:
            g = start(args, "practice-shot", ["--single", "--test=shot", f"--results={out}/shot.json"], log, headless=False)
            code = g.wait(timeout=120)
        all_ok &= show("screenshot", read(f"{out}/shot.json"), code)

    if args.only in (None, "single"):
        for attempt in range(30):
            with open(os.path.join(out, "single.log"), "w") as log:
                g = start(args, "practice-l1-single", ["--single", "--test=single", f"--results={out}/single.json",
                                                        f"--save={out}/save.json"], log)
                try:
                    code = g.wait(timeout=300)
                except subprocess.TimeoutExpired:
                    g.terminate()
                    code = g.wait(timeout=30)
            if code != REFUSED:
                break
            time.sleep(20)   # the admission broker said not now
        all_ok &= show("alone", read(f"{out}/single.json"), code)

    if args.only in (None, "mp"):
        for attempt in range(30):
            with open(os.path.join(out, "host.log"), "w") as hl, open(os.path.join(out, "joiner.log"), "w") as jl:
                host = start(args, "practice-l1-host", ["--host", f"--port={args.port}", "--test=mp",
                                                         f"--results={out}/host.json", f"--save={out}/host-save.json"], hl)
                time.sleep(2)
                joiner = start(args, "practice-l1-joiner", ["--join=127.0.0.1", f"--port={args.port}", "--test=mp",
                                                             f"--results={out}/joiner.json"], jl)
                try:
                    hcode = host.wait(timeout=300)
                    jcode = joiner.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    host.terminate()
                    joiner.terminate()
                    hcode = host.wait(timeout=30)
                    jcode = joiner.wait(timeout=30)
            if REFUSED not in (hcode, jcode):
                break
            for g in (host, joiner):
                if g.poll() is None:
                    g.terminate()
                    g.wait(timeout=30)
            time.sleep(20)
        all_ok &= show("host", read(f"{out}/host.json"), hcode)
        all_ok &= show("joiner", read(f"{out}/joiner.json"), jcode)

    print("ALL PASS" if all_ok else "SOME FAILED", "-", out)
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
