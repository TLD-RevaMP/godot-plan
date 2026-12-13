#!/usr/bin/env python3
"""Milestone L3b: the C# loader in a Windows build of the C# practice game, run under Proton.

    python3 tools/l3bcheck.py --mingw DIR --proton PATH [--godot PATH] [--dotnet DIR] [--out DIR] [--admit CMD]

1. Exports the C# game for Windows (release template, .NET bundled in data_PracticeCs_windows_x86_64/).
2. Builds the proxy DLL (avrt.dll, with llvm-mingw from --mingw), the boot assembly and the Turbo mod.
3. Runs the game under Proton (--proton: the `proton` script) in its own prefix (out/prefix): unmodded.
4. Puts avrt.dll and revamp/ (boot assembly, mods) next to the game's .exe and runs it again with no DLL override:
   Proton (GE-Proton 11-3 tested) loads the avrt.dll from the game's folder anyway, so the mod loads.
5. Runs it with WINEDLLOVERRIDES="avrt=n,b" as well: the proxy starts the boot assembly, which loads Turbo; Harmony
   patches an instance method (twice the engine force) and a static one (a message prefix).
6. Checks that none of the game's own files changed (only files were added next to them).
Standard library only. Paths given to the game are Windows paths on Proton's Z: drive.
"""
import argparse
import hashlib
import json
import os
import shlex
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REFUSED = 75   # the admission command's "not now"


def digest_tree(root):
    out = {}
    for d, _, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            with open(p, "rb") as fh:
                out[os.path.relpath(p, root)] = hashlib.sha256(fh.read()).hexdigest()
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT_MONO", "godot"))
    p.add_argument("--dotnet", default=os.environ.get("DOTNET_ROOT", ""))
    p.add_argument("--mingw", required=True, help="llvm-mingw bin folder")
    p.add_argument("--proton", required=True, help="the proton script")
    p.add_argument("--steam", default=os.path.expanduser("~/.local/share/Steam"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l3b-" + time.strftime("%Y%m%d-%H%M%S")))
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
    rc = sh([args.godot, "--headless", "--path", proj, "--export-release", "Windows", os.path.join(game, "practice-cs.exe")],
            "export.log")
    data = os.path.join(game, "data_PracticeCs_windows_x86_64")
    check("the C# game exports for Windows, with .NET bundled",
          rc == 0 and os.path.exists(os.path.join(data, "hostfxr.dll")) and os.path.exists(os.path.join(data, "PracticeCs.dll")))
    built = os.path.join(out, "built")
    os.makedirs(built, exist_ok=True)
    loader_src = os.path.join(proj, "mods", "loader")
    ok = sh([os.path.join(args.mingw, "x86_64-w64-mingw32-clang"), "-shared", "-O2", "-o", os.path.join(built, "avrt.dll"),
             os.path.join(loader_src, "avrt_proxy.c"), os.path.join(loader_src, "avrt.def")], "build.log") == 0
    ok &= sh(["dotnet", "build", "-c", "Release", "-o", os.path.join(built, "boot")], "build.log", loader_src) == 0
    ok &= sh(["dotnet", "publish", "-c", "Release", "-o", os.path.join(built, "turbo")], "build.log",
             os.path.join(proj, "mods", "turbo")) == 0
    check("the proxy DLL, the boot assembly and the mod build", ok)
    before = digest_tree(game)

    prefix = os.path.join(out, "prefix")
    os.makedirs(prefix, exist_ok=True)

    def run(name, overrides):
        cmd = ["env", f"STEAM_COMPAT_DATA_PATH={prefix}", f"STEAM_COMPAT_CLIENT_INSTALL_PATH={args.steam}"]
        if overrides:
            cmd.append(f"WINEDLLOVERRIDES={overrides}")
        cmd += [args.proton, "run", "./practice-cs.exe", "--headless", "--", "--test=drive",
                f"--results=Z:{out}/{name}.json"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-cs-win-{name}", "--", *cmd]
        code = REFUSED
        for _ in range(40):
            with open(os.path.join(out, f"{name}.log"), "w") as log:
                code = subprocess.run(cmd, cwd=game, stdout=log, stderr=subprocess.STDOUT, timeout=600).returncode
            if code != REFUSED:
                break
            time.sleep(15)
        try:
            with open(f"{out}/{name}.json") as f:
                return code, json.load(f)
        except (OSError, ValueError):
            return code, {}

    def logs():
        text = ""
        for f in (os.path.join(game, "revamp-shim.log"), os.path.join(game, "revamp", "revamp-boot.log")):
            if os.path.exists(f):
                with open(f) as fh:
                    text += fh.read()
                os.remove(f)
        return text

    # 3. Unmodded.
    code, vanilla = run("vanilla", "")
    base = float(vanilla.get("metres", 0))
    check("the unmodded Windows build runs under Proton", code == 0 and vanilla.get("ok") is True, f"{base:.1f} m")

    # 4-5. With the proxy and the mod.
    shutil.copy2(os.path.join(built, "avrt.dll"), game)
    rev = os.path.join(game, "revamp")
    os.makedirs(os.path.join(rev, "mods", "lib"), exist_ok=True)
    for f in ("RevaMPBoot.dll", "RevaMPBoot.deps.json"):
        shutil.copy2(os.path.join(built, "boot", f), rev)
    shutil.copy2(os.path.join(built, "turbo", "Turbo.dll"), os.path.join(rev, "mods"))
    shutil.copy2(os.path.join(built, "turbo", "0Harmony.dll"), os.path.join(rev, "mods", "lib"))

    code, plain = run("no-override", "")
    log = logs()
    check("with no DLL override, Proton still loads the proxy from the game's folder",
          code == 0 and "[revamp-shim]" in log and float(plain.get("metres", 0)) > base * 1.3,
          f"{float(plain.get('metres', 0)):.1f} m")

    code, modded = run("turbo", "avrt=n,b")
    log = logs()
    metres = float(modded.get("metres", 0))
    check("the proxy passes avrt.dll through", "(14 of 14 functions found)" in log)
    check("the proxy redirects the game's GetProcAddress", "the game asked for hostfxr_get_runtime_delegate" in log)
    check("the boot assembly starts and finds the game's assembly",
          "[revamp-boot] game assembly PracticeCs loaded" in log)
    check("the mod loads into the game's load context", "Turbo.dll: loaded" in log)
    check("Harmony postfix on an instance method: the car goes further", metres > base * 1.3,
          f"{metres:.1f} m against {base:.1f} m")
    check("Harmony prefix on a static method: the message changes", str(modded.get("said", "")).startswith("[harmony]"),
          str(modded.get("said", "")))
    check("the game still runs to the end", code == 0 and modded.get("ok") is True)

    # 6. The game's own files are untouched.
    after = digest_tree(game)
    changed = [f for f in before if after.get(f) != before[f]]
    check("none of the game's own files changed", not changed, ", ".join(changed[:5]))

    ok = all(results)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
