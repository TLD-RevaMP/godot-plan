#!/usr/bin/env python3
"""Profiling a release build with RevaMP's loader (mods/revamp/perf.gd), where Godot's own profiler doesn't exist:
the crowd test (see tools/profile.py) on the exported game, with the loader timing nothing, chosen methods, or
every method of the game.

    python3 tools/perfcheck.py [--project DIR] [--crowd N] [--time SPEC ...] [--runs N] [--template FILE]
                               [--loader DIR] [--godot PATH] [--admit CMD] [--out DIR]

SPEC is what `-- --revamp-time=` gets: "none", "all", or "res://scripts/item.gd::_physics_process,...". Prints, per
spec, the frame times the test measured, what the loader recorded, and the timed methods. Exit code 0 when every
run passes its checks and the loader's numbers agree with the test's. Standard library only.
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
sys.path.insert(0, HERE)
import physicscheck  # noqa: E402

REFUSED = 75


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "perf-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--crowd", type=int, default=2000)
    p.add_argument("--time", nargs="*", default=["none", "res://scripts/item.gd::_physics_process", "all"])
    p.add_argument("--runs", type=int, default=1)
    p.add_argument("--top", type=int, default=10)
    p.add_argument("--template", default="")
    p.add_argument("--loader", default=os.path.join(os.path.dirname(HERE), "mods", "revamp"),
                   help="RevaMP's loader to install (default: this one, also for an older --project)")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, ".gdignore"), "a").close()
    proj = os.path.join(out, "practice")
    physicscheck.copy_project(os.path.abspath(args.project), proj, "godot", "vehicle", True, args.template)
    game = os.path.join(out, "game")
    os.makedirs(game, exist_ok=True)
    exe = os.path.join(game, "practice.x86_64")
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", proj, "--import"], stdout=log, stderr=subprocess.STDOUT,
                       timeout=300)
        r = subprocess.run([args.godot, "--headless", "--path", proj, "--export-release", "Linux", exe], stdout=log,
                           stderr=subprocess.STDOUT, timeout=600)
    if r.returncode != 0 or not os.path.exists(exe):
        print("export failed, see", os.path.join(out, "export.log"))
        return 1
    # The loader as players would have it: next to the game, through override.cfg, no other mods.
    shutil.copytree(os.path.abspath(args.loader), os.path.join(game, "revamp"),
                    ignore=shutil.ignore_patterns("*.uid", "mods"))
    with open(os.path.join(game, "override.cfg"), "w") as f:
        f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{os.path.join(game, "revamp")}/loader.gd"\n')

    ok = True
    rows = []
    for spec in args.time:
        for n in range(args.runs):
            tag = ("none" if spec == "none" else "all" if spec == "all" else "some") + f"{n + 1}"
            res_path, perf_path = os.path.join(out, f"{tag}.json"), os.path.join(out, f"{tag}-perf.json")
            cmd = [exe, "--headless", "--fixed-fps", "60", "--", "--single", "--test=crowd", f"--crowd={args.crowd}",
                   f"--results={res_path}", f"--save={out}/{tag}-save.json", f"--revamp-perf-out={perf_path}"]
            if spec != "none":
                cmd.append(f"--revamp-time={spec}")
            if args.admit:
                cmd = [*shlex.split(args.admit), f"practice-perf-{tag}", "--", *cmd]
            print(f"== {tag}: {args.crowd} items, timing {spec}", flush=True)
            with open(os.path.join(out, f"{tag}.log"), "w") as log:
                while True:
                    code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=900, cwd=game).returncode
                    if code != REFUSED:
                        break
                    time.sleep(20)
            try:
                res = json.load(open(res_path))
                perf = json.load(open(perf_path))
            except (OSError, ValueError) as e:
                print("   FAIL: no results:", e)
                ok = False
                continue
            c = res["info"].get("crowd", {})
            passed = res.get("ok") is True and code == 0
            # The loader's frame times and the test's measure the same frames: over the whole run they must be
            # about as many, and the loader's must include the test's drive.
            agree = perf.get("frames_total", 0) >= c.get("stand_frames", 0) + c.get("drive_frames", 0)
            log_text = open(os.path.join(out, f"{tag}.log")).read()
            agree &= ("[revamp] active:" in log_text or "[revamp] no hooks" in log_text) and "SCRIPT ERROR" not in log_text
            if spec not in ("none", "all"):
                agree &= all(m["calls"] > 0 for m in perf.get("methods", [])) and len(perf.get("methods", [])) == len(spec.split(","))
            print(f"   {'PASS' if passed else 'FAIL'} (exit {code}); the loader saw {perf.get('frames_total')} frames"
                  f"{'' if agree else ' (too few)'}", flush=True)
            for chk in res.get("checks", []):
                if not chk["ok"]:
                    print(f"   FAIL  {chk['name']}  [{chk.get('detail', '')}]")
            ok &= passed and agree
            rows.append((tag, spec, c, perf))

    print("\n| | " + " | ".join(t for t, *_ in rows) + " |")
    print("| --- |" + " --- |" * len(rows))
    for label, get in (("timed methods", lambda c, pf: len(pf.get("methods", []))),
                       ("stand: frame mean, ms (the test)", lambda c, pf: c.get("stand_frame_mean_ms")),
                       ("drive: frame mean, ms (the test)", lambda c, pf: c.get("drive_frame_mean_ms")),
                       ("drive: frame p99, ms (the test)", lambda c, pf: c.get("drive_frame_p99_ms")),
                       ("whole run: frames (the loader)", lambda c, pf: pf.get("frames_total")),
                       ("whole run: frame mean, ms (the loader)", lambda c, pf: pf.get("frame_mean_ms")),
                       ("whole run: frame max, ms (the loader)", lambda c, pf: pf.get("frame_max_ms"))):
        print(f"| {label} | " + " | ".join(str(get(c, pf)) for _, _, c, pf in rows) + " |")
    for tag, spec, c, perf in rows:
        if not perf.get("methods"):
            continue
        print(f"\n### {tag}: the timed methods with the most time (whole run, {perf.get('frames_total')} frames)\n")
        print("| method | calls | ms per frame | µs per call |")
        print("| --- | --- | --- | --- |")
        for m in perf["methods"][:args.top]:
            print(f"| `{m['method']}` | {m['calls']} | {m['ms_per_frame']} | {m['us_per_call']} |")
    with open(os.path.join(out, "summary.json"), "w") as f:
        json.dump([{"tag": t, "spec": s, "crowd": c, "perf": pf} for t, s, c, pf in rows], f, indent=1)
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
