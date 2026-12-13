#!/usr/bin/env python3
"""Milestone L3: our own .NET code and Harmony in the exported (release) C# practice game, from outside.

    python3 tools/l3check.py [--godot PATH_TO_MONO_GODOT] [--dotnet DIR] [--out DIR] [--admit CMD]

1. Exports the C# game (release template; .NET is bundled in data_PracticeCs_linuxbsd_x86_64/).
2. Builds the native shim (cc), the boot assembly and the Turbo mod (dotnet).
3. Runs the game unmodded: the car's distance.
4. Runs it with DOTNET_STARTUP_HOOKS set to a probe: .NET's own hook should NOT run (Godot hosts .NET as a component).
5. Runs it with LD_PRELOAD=librevamp_shim.so and REVAMP_BOOT: the boot assembly starts, loads Turbo into the game's
   load context, Harmony patches an instance method (twice the engine force) and a static one (a message prefix).
The game's files are never changed: only environment variables. Needs Godot 4.8 .NET with its Linux release export
template, the .NET 10 SDK and a C compiler. Standard library only.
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
REFUSED = 75   # the admission command's "not now"


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT_MONO", "godot"))
    p.add_argument("--dotnet", default=os.environ.get("DOTNET_ROOT", ""), help="folder with the dotnet command")
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l3-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    out = os.path.abspath(args.out)
    proj = os.path.abspath(args.project)
    os.makedirs(out, exist_ok=True)
    # Godot's editor must not scan our build output (a Proton prefix there links its z: drive to /).
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    env = dict(os.environ, DOTNET_CLI_TELEMETRY_OPTOUT="1", DOTNET_NOLOGO="1")
    if args.dotnet:
        env["PATH"] = args.dotnet + os.pathsep + env["PATH"]
        env["DOTNET_ROOT"] = args.dotnet
    results = []

    def check(name, ok, detail=""):
        results.append(ok)
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail else ""))

    def sh(cmd, log, cwd=None):
        with open(os.path.join(out, log), "a") as f:
            return subprocess.run(cmd, cwd=cwd, env=env, stdout=f, stderr=subprocess.STDOUT, timeout=900).returncode

    # 1-2. Export and build.
    game = os.path.join(out, "game")
    os.makedirs(game, exist_ok=True)
    exe = os.path.join(game, "practice-cs.x86_64")
    rc = sh([args.godot, "--headless", "--path", proj, "--export-release", "Linux", exe], "export.log")
    data = os.path.join(game, "data_PracticeCs_linuxbsd_x86_64")
    check("the C# game exports, with .NET bundled", rc == 0 and os.path.exists(os.path.join(data, "PracticeCs.dll"))
          and os.path.exists(os.path.join(data, "libhostfxr.so")))
    loader = os.path.join(out, "loader")
    os.makedirs(os.path.join(loader, "mods", "lib"), exist_ok=True)
    ok = sh(["cc", "-shared", "-fPIC", "-O2", "-o", os.path.join(loader, "librevamp_shim.so"),
             os.path.join(proj, "mods", "loader", "shim.c"), "-ldl"], "build.log") == 0
    ok &= sh(["dotnet", "build", "-c", "Release", "-o", loader], "build.log", os.path.join(proj, "mods", "loader")) == 0
    turbo_out = os.path.join(out, "turbo")
    ok &= sh(["dotnet", "publish", "-c", "Release", "-o", turbo_out], "build.log", os.path.join(proj, "mods", "turbo")) == 0
    probe_out = os.path.join(out, "hookprobe")
    ok &= sh(["dotnet", "build", "-c", "Release", "-o", probe_out], "build.log", os.path.join(proj, "mods", "hookprobe")) == 0
    if ok:
        shutil.copy2(os.path.join(turbo_out, "Turbo.dll"), os.path.join(loader, "mods"))
        shutil.copy2(os.path.join(turbo_out, "0Harmony.dll"), os.path.join(loader, "mods", "lib"))
    check("the shim, the boot assembly and the mods build", ok)

    def run(name, extra_env):
        cmd = [exe, "--headless", "--", "--test=drive", f"--results={out}/{name}.json"]
        if extra_env:
            cmd = ["env", *[f"{k}={v}" for k, v in extra_env.items()], *cmd]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-cs-{name}", "--", *cmd]
        code = REFUSED
        for _ in range(40):
            with open(os.path.join(out, f"{name}.log"), "w") as log:
                code = subprocess.run(cmd, cwd=game, stdout=log, stderr=subprocess.STDOUT, timeout=300).returncode
            if code != REFUSED:
                break
            time.sleep(15)
        try:
            with open(f"{out}/{name}.json") as f:
                res = json.load(f)
        except (OSError, ValueError):
            res = {}
        with open(os.path.join(out, f"{name}.log")) as f:
            return code, res, f.read()

    # 3. Unmodded.
    code, vanilla, _ = run("vanilla", {})
    base = float(vanilla.get("metres", 0))
    check("the unmodded game drives its car", code == 0 and vanilla.get("ok") is True, f"{base:.1f} m")

    # 4. .NET's own startup hook.
    code, _, log = run("startuphook", {"DOTNET_STARTUP_HOOKS": os.path.join(probe_out, "HookProbe.dll")})
    check(".NET's DOTNET_STARTUP_HOOKS does not run in a Godot game (so we need the shim)",
          code == 0 and "[hookprobe]" not in log)

    # 5. The shim, the boot assembly, Harmony.
    code, modded, log = run("turbo", {"LD_PRELOAD": os.path.join(loader, "librevamp_shim.so"),
                                      "REVAMP_BOOT": os.path.join(loader, "RevaMPBoot.dll")})
    metres = float(modded.get("metres", 0))
    check("the shim starts our boot assembly", "[revamp-boot] started" in log)
    check("the boot assembly finds the game's assembly", "[revamp-boot] game assembly PracticeCs loaded" in log)
    check("the mod loads into the game's load context", "Turbo.dll: loaded" in log)
    check("Harmony postfix on an instance method: the car goes further", metres > base * 1.3,
          f"{metres:.1f} m against {base:.1f} m")
    check("Harmony prefix on a static method: the message changes", str(modded.get("said", "")).startswith("[harmony]"),
          str(modded.get("said", "")))
    check("the game still runs to the end", code == 0 and modded.get("ok") is True)

    ok = all(results)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
