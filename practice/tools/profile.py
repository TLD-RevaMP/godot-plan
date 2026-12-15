#!/usr/bin/env python3
"""Profiles the practice game's crowd test (`-- --test=crowd`): many items along the road, the player standing,
then driving through them. Headless, one physics step a frame (`--fixed-fps 60`), as fast as the machine goes.

    python3 tools/profile.py [--crowd N] [--physics godot|jolt] [--wheels vehicle|own] [--modes profiled,debug,release]
                             [--template FILE] [--top N] [--godot PATH] [--admit CMD] [--out DIR]

Modes:
  profiled  the project run by the editor binary (a debug build) with Godot's own profiler on, through
            tools/profile_listen.gd (the editor's side of the remote debugger): per-function script times, the
            frame's process and physics times, the Performance monitors.
  debug     the same debug run without the profiler: what the profiler itself costs.
  release   the game exported with the release template (what players run), no profiler possible: frame times only.
The game's own frame times (wall time per frame) come from the test in every mode. Prints a table per phase and the
most expensive script functions. Exit code 0 when every run passes its checks. Standard library only.
"""
import argparse
import json
import os
import shlex
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import physicscheck  # noqa: E402  (copy_project)

REFUSED = 75


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def run_game(cmd, name, admit, log_path, timeout=600):
    if admit:
        cmd = [*shlex.split(admit), name, "--", *cmd]
    with open(log_path, "w") as log:
        while True:
            code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=timeout).returncode
            if code != REFUSED:
                return code
            log.write("\n[profile.py] refused by the admission broker, retrying in 20 s\n")
            log.flush()
            time.sleep(20)


def stats(values):
    v = sorted(values)
    if not v:
        return {}
    n = len(v)
    return {"mean": sum(v) / n, "p50": v[n // 2], "p95": v[int(n * 0.95)], "p99": v[int(n * 0.99)], "max": v[-1]}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "profile-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--crowd", type=int, default=2000)
    p.add_argument("--physics", choices=sorted(physicscheck.ENGINES), default="godot")
    p.add_argument("--wheels", choices=["vehicle", "own"], default="vehicle")
    p.add_argument("--template", default="", help="a custom release template (e.g. a double-precision build)")
    p.add_argument("--modes", default="profiled,debug,release")
    p.add_argument("--runs", type=int, default=1, help="runs per mode")
    p.add_argument("--top", type=int, default=15)
    p.add_argument("--native", action="store_true", help="the profiler also times calls into the engine")
    p.add_argument("--display", default="", help="draw: a command that gives the game a display, e.g. "
                   "'gamescope --backend headless -W 1280 -H 720 --' (vsync off; the profiled run adds the renderer's "
                   "own profiler)")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, ".gdignore"), "w"):
        pass
    proj = os.path.join(out, "practice")
    physicscheck.copy_project(args.project, proj, args.physics, args.wheels, True, args.template)
    subprocess.run([args.godot, "--headless", "--path", proj, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, timeout=300)
    modes = args.modes.split(",")
    exe = os.path.join(out, "export", "practice.x86_64")
    if "release" in modes:
        os.makedirs(os.path.dirname(exe), exist_ok=True)
        r = subprocess.run([args.godot, "--headless", "--path", proj, "--export-release", "Linux", exe],
                           capture_output=True, text=True, timeout=600)
        if r.returncode != 0 or not os.path.exists(exe):
            print("export failed:", r.stdout[-2000:], r.stderr[-2000:])
            return 1
    wrap = shlex.split(args.display) if args.display else []
    game_args = ["--disable-vsync", "--fixed-fps", "60"] if args.display else ["--headless", "--fixed-fps", "60"]
    test_args = ["--", "--single", "--test=crowd", f"--crowd={args.crowd}"]
    ok = True
    columns = []   # (label, {phase: frame stats in ms})
    profiles = []
    for mode in modes:
        for n in range(args.runs):
            tag = f"{mode}{n + 1}"
            results = os.path.join(out, f"{tag}.json")
            run_args = [*test_args, f"--results={results}", f"--save={out}/{tag}-save.json"]
            listener = None
            prof_path = os.path.join(out, f"{tag}-profile.json")
            if mode == "release":
                cmd = [exe, *game_args, *run_args]
            elif mode == "debug":
                cmd = [args.godot, *game_args, "--path", proj, *run_args]
            elif mode == "profiled":
                port = free_port()
                lcmd = [args.godot, "--headless", "--script", os.path.join(HERE, "profile_listen.gd"), "--",
                        f"--port={port}", f"--out={prof_path}", "--wait=1800"] + (["--native"] if args.native else []) + (
                        ["--visual"] if args.display else [])
                listener = subprocess.Popen(lcmd, stdout=open(os.path.join(out, f"{tag}-listen.log"), "w"),
                                            stderr=subprocess.STDOUT)
                time.sleep(2)
                cmd = [args.godot, *game_args, "--path", proj, "--remote-debug", f"tcp://127.0.0.1:{port}", *run_args]
            else:
                print("unknown mode", mode)
                return 1
            print(f"== {tag}: {args.crowd} items, {args.physics} physics, {args.wheels} wheels"
                  f"{', drawn' if args.display else ''}", flush=True)
            code = run_game(wrap + cmd, f"practice-profile-{tag}", args.admit, os.path.join(out, f"{tag}.log"))
            if listener:
                try:
                    listener.wait(timeout=60)
                except subprocess.TimeoutExpired:
                    listener.kill()
            try:
                with open(results) as f:
                    res = json.load(f)
            except (OSError, ValueError) as e:
                res = {"ok": False, "checks": [{"name": "results", "ok": False, "detail": str(e)}], "info": {}}
            passed = bool(res.get("ok")) and code == 0
            ok &= passed
            print(f"   {'PASS' if passed else 'FAIL'} (exit {code})", flush=True)
            for c in res.get("checks", []):
                if not c["ok"]:
                    print(f"   FAIL  {c['name']}  [{c.get('detail', '')}]")
            columns.append((tag, res.get("info", {}).get("crowd", {})))
            if listener and os.path.exists(prof_path):
                with open(prof_path) as f:
                    profiles.append((tag, json.load(f)))

    print()
    keys = []
    for _, c in columns:
        keys += [k for k in c if k not in keys]
    print("| | " + " | ".join(t for t, _ in columns) + " |")
    print("| --- |" + " --- |" * len(columns))
    for k in keys:
        print(f"| {k} | " + " | ".join(str(c.get(k, "")) for _, c in columns) + " |")

    for tag, prof in profiles:
        for phase in ("stand", "drive"):
            ph = prof["phases"].get(phase)
            if not ph:
                continue
            frames = ph["frames"]
            n = max(len(frames), 1)
            print(f"\n### {tag}, {phase}: {len(frames)} frames, as Godot's profiler measured them (ms per frame)\n")
            print("| | mean | p50 | p95 | p99 | max |")
            print("| --- | --- | --- | --- | --- | --- |")
            for label, idx in (("frame", 1), ("process", 2), ("physics", 3), ("scripts (top functions' self time)", 4)):
                s = stats([f[idx] * 1000.0 for f in frames])
                print(f"| {label} | " + " | ".join(f"{s[k]:.3f}" for k in ("mean", "p50", "p95", "p99", "max")) + " |")
            print(f"\nThe script functions with the most self time (ms per frame, averaged over the phase):\n")
            print("| function | calls per frame | self | total |")
            print("| --- | --- | --- | --- |")
            for fn in ph["functions"][:args.top]:
                print(f"| `{fn['name']}` | {fn['calls'] / n:.1f} | {fn['self_s'] * 1000 / n:.3f} | {fn['total_s'] * 1000 / n:.3f} |")
            if ph.get("visual"):
                # Godot's visual profiler sends, per stage, the time since the frame began (CPU and GPU), not the
                # stage's own time: a stage takes until the next one starts.
                vis = ph["visual"]
                cpu_total, gpu_total = max(v["cpu_ms"] for v in vis), max(v["gpu_ms"] for v in vis)
                stages = []
                for a, b in zip(vis, vis[1:]):
                    stages.append((a["area"], b["cpu_ms"] - a["cpu_ms"], b["gpu_ms"] - a["gpu_ms"]))
                print(f"\nThe renderer, per drawn frame: {cpu_total:.3f} ms CPU, {gpu_total:.3f} ms GPU. Longest stages "
                      "(CPU / GPU ms): " + ", ".join(f"{n} {c:.3f}/{g:.3f}" for n, c, g in
                                                     sorted(stages, key=lambda t: -(t[1] + t[2]))[:6]))
            if ph["servers"]:
                print("\nServers (ms per frame):", ", ".join(f"{k} {v * 1000 / n:.3f}" for k, v in
                                                          sorted(ph["servers"].items(), key=lambda kv: -kv[1])[:10]))
        if prof.get("errors"):
            print(f"\n{tag}: {len(prof['errors'])} errors from the game, the first: {prof['errors'][0][:300]}")
        if prof.get("warnings"):
            print(f"\n{tag}: {len(prof['warnings'])} script warnings (debug builds send them), the first: {prof['warnings'][0][:300]}")
    with open(os.path.join(out, "summary.json"), "w") as f:
        json.dump({"columns": columns, "args": vars(args)}, f, indent=1)
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
