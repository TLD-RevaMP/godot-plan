#!/usr/bin/env python3
"""Milestone L2b: RevaMP's own loader hooks methods of the exported (binary token) practice game.

    python3 tools/l2bcheck.py [--godot PATH] [--project DIR] [--out DIR] [--admit CMD] [--port N]

1. Exports the game (release template, scripts as binary tokens) into two folders.
2. "rebuilt": the loader (mods/revamp, via override.cfg) rebuilds every game script from its token file, with no
   hooks, and the game's own checks must pass on the rebuilt scripts.
3. "hooks": the loader with mods/revamp/mods/hookdemo: one hook of each kind (before, instead, after, a static
   method, a physics method). The checks must pass, every hook must have run, and the car must go further.
4. The same hooked game as host and joiner: the two-player checks must pass.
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


def start(args, name, exe, game_args, log):
    cmd = [exe, "--headless", "--", *game_args]
    if args.admit:
        cmd = [*shlex.split(args.admit), name, "--", *cmd]
    return subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, cwd=os.path.dirname(exe))


REFUSED = 75   # the admission command's "not now" (memory pressure on the test machine)


def admitted(launch, attempts=40):
    """Runs launch() until the admission command lets it start: returns its exit code."""
    code = REFUSED
    for _ in range(attempts):
        code = launch()
        if code != REFUSED:
            return code
        time.sleep(15)
    return code


def wait(p, timeout=300):
    try:
        return p.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        p.terminate()
        return p.wait(timeout=30)


def read_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return ""


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l2b-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    p.add_argument("--port", type=int, default=27151)
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    # Godot's editor must not scan our build output.
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    os.makedirs(out, exist_ok=True)
    checks = []

    def check(name, ok, detail=""):
        checks.append(ok)
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail else ""))

    # 1. Export once, copy into two game folders, each with the loader and its own override.cfg.
    first = os.path.join(out, "rebuilt")
    os.makedirs(first, exist_ok=True)
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", args.project, "--import"], stdout=log,
                       stderr=subprocess.STDOUT, timeout=300)
        r = subprocess.run([args.godot, "--headless", "--path", args.project, "--export-release", "Linux",
                            os.path.join(first, "practice.x86_64")], stdout=log, stderr=subprocess.STDOUT, timeout=600)
    check("the game exports", r.returncode == 0)
    loader_src = os.path.join(args.project, "mods", "revamp")
    for name, with_mods in (("rebuilt", False), ("hooks", True)):
        game = os.path.join(out, name)
        os.makedirs(game, exist_ok=True)
        if name != "rebuilt":
            for f in ("practice.x86_64", "practice.pck"):
                shutil.copy2(os.path.join(first, f), game)
        loader = os.path.join(game, "revamp")
        shutil.rmtree(loader, ignore_errors=True)
        shutil.copytree(loader_src, loader, ignore=shutil.ignore_patterns("*.uid", *([] if with_mods else ["mods"])))
        with open(os.path.join(game, "override.cfg"), "w") as f:
            f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{loader}/loader.gd"\n')

    # 2. Every script rebuilt from its tokens, no hooks.
    game = os.path.join(out, "rebuilt")
    def run_rebuilt():
        with open(os.path.join(out, "rebuilt.log"), "w") as log:
            return wait(start(args, "practice-l2b-rebuilt", os.path.join(game, "practice.x86_64"),
                              ["--single", "--test=single", "--revamp-rebuild-all", f"--results={out}/rebuilt.json",
                               f"--save={out}/rebuilt-save.json"], log))
    code = admitted(run_rebuilt)
    log = read(os.path.join(out, "rebuilt.log"))
    res = read_json(f"{out}/rebuilt.json")
    rebuilt_line = next((l for l in log.splitlines() if l.startswith("[revamp] rebuilt")), "")
    n = len([f for f in os.listdir(os.path.join(args.project, "scripts")) if f.endswith(".gd")])
    check("the loader rebuilds every game script from its tokens", f"rebuilt {n} scripts" in rebuilt_line, rebuilt_line[9:80])
    check("the game runs on the rebuilt scripts", f"[revamp] active: {n} of {n}" in log)
    check("the game's checks pass on the rebuilt scripts", code == 0 and res.get("ok") is True,
          ", ".join(c["name"] for c in res.get("checks", []) if not c["ok"]))

    # 3. Hooks of each kind.
    game = os.path.join(out, "hooks")
    exe = os.path.join(game, "practice.x86_64")
    def run_hooks():
        with open(os.path.join(out, "hooks.log"), "w") as log:
            return wait(start(args, "practice-l2b-hooks", exe, ["--single", "--test=single",
                                                                f"--results={out}/hooks.json",
                                                                f"--save={out}/hooks-save.json"], log))
    code = admitted(run_hooks)
    log = read(os.path.join(out, "hooks.log"))
    res = read_json(f"{out}/hooks.json")
    counts = read_json(f"{out}/hooks-save.json.hooks.json")
    base = float(read_json(f"{out}/rebuilt.json").get("info", {}).get("drive_metres", 0))
    metres = float(res.get("info", {}).get("drive_metres", 0))
    check("only the hooked scripts are rebuilt", "rebuilt 2 scripts" in log and "[revamp] active: 2 of 2" in log)
    check("before: Main.say gets its text changed", "[practice] [hooked] Playing alone" in log)
    check("instead: Main.spawn_point runs through the hook", counts.get("spawn_point", 0) >= 1, str(counts))
    check("after, on a static method: Main._xf_to_array", counts.get("xf_to_array", 0) >= 8)
    force = float(res.get("info", {}).get("drive_force_max", 0))
    base_force = float(read_json(f"{out}/rebuilt.json").get("info", {}).get("drive_force_max", 0))
    check("after, on a physics method: the engine pushes twice as hard", counts.get("turbo_frames", 0) > 100 and
          base_force > 0 and 1.9 < force / base_force < 2.1,
          f"{force:.0f} N against {base_force:.0f} N; drove {metres:.1f} m against {base:.1f} m")
    check("after: Main.save_game wrote the hooks' report", bool(counts))
    check("the game's checks pass with the hooks", code == 0 and res.get("ok") is True,
          ", ".join(c["name"] for c in res.get("checks", []) if not c["ok"]))

    # 4. Two players, both hooked.
    codes = {}

    def run_pair():
        with open(os.path.join(out, "host.log"), "w") as hl, open(os.path.join(out, "joiner.log"), "w") as jl:
            host = start(args, "practice-l2b-host", exe, ["--host", f"--port={args.port}", "--test=mp",
                                                         f"--results={out}/host.json",
                                                         f"--save={out}/host-save.json"], hl)
            time.sleep(2)
            joiner = start(args, "practice-l2b-joiner", exe, ["--join=127.0.0.1", f"--port={args.port}", "--test=mp",
                                                              f"--results={out}/joiner.json"], jl)
            codes["host"] = wait(host)
            codes["joiner"] = wait(joiner, 60)
        return REFUSED if REFUSED in codes.values() else codes["host"]
    admitted(run_pair)
    hcode, jcode = codes.get("host", -1), codes.get("joiner", -1)
    h = read_json(f"{out}/host.json")
    j = read_json(f"{out}/joiner.json")
    check("two hooked players: the host's checks pass", hcode == 0 and h.get("ok") is True,
          ", ".join(c["name"] for c in h.get("checks", []) if not c["ok"]))
    check("two hooked players: the joiner's checks pass", jcode == 0 and j.get("ok") is True)

    ok = all(checks)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
