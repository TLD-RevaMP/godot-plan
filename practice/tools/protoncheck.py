#!/usr/bin/env python3
"""The GDScript practice game's Windows build under Proton, with RevaMP's loader (Track 2 step 6).

    python3 tools/protoncheck.py --proton PATH [--steam DIR] [--godot PATH] [--admit CMD] [--out DIR]

1. Exports the game for Windows (Godot's Windows release template must be installed).
2. Runs it under Proton (--proton: the `proton` script) in its own prefix (out/prefix): the game's own checks.
3. Puts RevaMP's loader and the hookdemo mod next to it and runs it again, once per way of writing the loader's path
   in override.cfg: the Linux path, the same path as Windows programs under Proton see it (Z:...), and a path
   relative to the game's folder. Which of them works decides what an installer writes.
4. After each run, the rebuilt scripts must be gone from the prefix's user folder.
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
REFUSED = 75


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--proton", required=True)
    p.add_argument("--steam", default=os.path.expanduser("~/.local/share/Steam"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "proton-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    # Godot's editor must not scan our build output (a Proton prefix there links its z: drive to /).
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    open(os.path.join(out, ".gdignore"), "a").close()
    results = []

    def check(name, ok, detail=""):
        results.append(ok)
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail else ""), flush=True)

    game = os.path.join(out, "game")
    os.makedirs(game, exist_ok=True)
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", args.project, "--import"], stdout=log,
                       stderr=subprocess.STDOUT, timeout=300)
        rc = subprocess.run([args.godot, "--headless", "--path", args.project, "--export-release", "Windows",
                             os.path.join(game, "practice.exe")], stdout=log, stderr=subprocess.STDOUT, timeout=600).returncode
    check("the game exports for Windows", rc == 0 and os.path.exists(os.path.join(game, "practice.pck")))
    prefix = os.path.join(out, "prefix")
    os.makedirs(prefix, exist_ok=True)

    def run(name):
        cmd = ["env", f"STEAM_COMPAT_DATA_PATH={prefix}", f"STEAM_COMPAT_CLIENT_INSTALL_PATH={args.steam}",
               args.proton, "run", "./practice.exe", "--headless", "--", "--single", "--test=single",
               f"--results=Z:{out}/{name}.json", f"--save=Z:{out}/{name}-save.json"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-proton-{name}", "--", *cmd]
        code = REFUSED
        for _ in range(40):
            with open(os.path.join(out, f"{name}.log"), "w") as log:
                code = subprocess.run(cmd, cwd=game, stdout=log, stderr=subprocess.STDOUT, timeout=900).returncode
            if code != REFUSED:
                break
            time.sleep(15)
        try:
            with open(f"{out}/{name}.json") as f:
                res = json.load(f)
        except (OSError, ValueError):
            res = {}
        with open(os.path.join(out, f"{name}.log"), errors="replace") as f:
            return code, res, f.read()

    code, res, _ = run("vanilla")
    check("the Windows build runs under Proton: the game's checks pass", code == 0 and res.get("ok") is True,
          ", ".join(c["name"] for c in res.get("checks", []) if not c["ok"]))

    loader = os.path.join(game, "revamp")
    shutil.copytree(os.path.join(args.project, "mods", "revamp"), loader,
                    ignore=shutil.ignore_patterns("*.uid", "beacon", "worldnow"))
    users = os.path.join(prefix, "pfx", "drive_c", "users")
    ways = [("linux-path", f"{loader}/loader.gd"), ("z-path", f"Z:{loader}/loader.gd"),
            ("relative", "revamp/loader.gd")]
    ways_ok = {}
    for name, path in ways:
        with open(os.path.join(game, "override.cfg"), "w") as f:
            f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{path}"\n')
        code, res, log = run(name)
        # A Windows release build is a GUI program: under Proton its output doesn't reach the log. Godot's own log
        # file in the prefix has it, and the hookdemo mod writes what its hooks saw next to the save.
        logs_dir = os.path.join(users, "steamuser", "AppData", "Roaming", "Godot", "app_userdata", "TLD Practice", "logs")
        glog = os.path.join(logs_dir, "godot.log")
        log = open(glog, errors="replace").read() if os.path.exists(glog) else log
        try:
            counts = json.load(open(f"{out}/{name}-save.json.hooks.json"))
        except (OSError, ValueError):
            counts = {}
        hooked = "[revamp] rebuilt 2 scripts" in log and counts.get("say", 0) >= 1 and counts.get("turbo_frames", 0) > 100
        works = hooked and code == 0 and res.get("ok") is True
        ways_ok[name] = works
        # Not every way has to work: which do is what this finds out.
        why = "hooked, checks pass" if works else next((l.strip() for l in log.splitlines()
                                                        if "revamp" in l.lower() or "autoload" in l.lower()), "no loader output")
        if not works and "[revamp]" in log:
            why = " / ".join(l.strip() for l in log.splitlines() if "[revamp]" in l)
        print(f"  {'yes ' if works else 'no  '}  override.cfg with the {name.replace('-', ' ')}: the loader hooks the game"
              f"  [{why[:200]}]", flush=True)
        left = [f for _, _, fs in os.walk(users) for f in fs if f.startswith("rebuilt-")] if os.path.isdir(users) else []
        if hooked:
            check(f"{name}: the rebuilt scripts are gone after the game", not left, ", ".join(left))
    check("the loader gets into the Windows build under Proton one way or another", any(ways_ok.values()))
    ok = all(results)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
