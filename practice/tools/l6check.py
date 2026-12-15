#!/usr/bin/env python3
"""Milestone L6: a test script drives the practice game through RevaMP's test bridge.

    python3 tools/l6check.py [--godot PATH] [--project DIR] [--out DIR] [--admit CMD] [--port N]

Exports the practice game (release build, binary tokens) with RevaMP's loader (mods/revamp, via override.cfg) and
the beacon mod. Then, with nothing but bridge commands (tools/bridge.py):
1. alone: walks, gets into the car, drives, brakes, saves, drives on, loads, and the car is back; reads bodies and
   errors; two connections at once; a bug report; quits through the bridge.
2. two players, each game with its own bridge: the joiner puts a beacon down with the beacon mod's own bridge
   command and walks; the host sees both.
3. the bridge: only on the loopback address, and not there at all without --revamp-bridge (the game's own L1 checks
   run in that game and must still pass).
Standard library only.
"""
import argparse
import json
import math
import os
import shlex
import shutil
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from bridge import Bridge  # noqa: E402

REFUSED = 75   # the admission command's "not now"
PLAYERS = "/root/Main/Players"
CAR = "/root/Main/Car"


def v3(p):
    return f"Vector3({p[0]}, {p[1]}, {p[2]})"


def dist(a, b):
    return math.dist(a, b)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "l6-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    p.add_argument("--port", type=int, default=27170)
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    open(os.path.join(os.path.dirname(out), ".gdignore"), "a").close()
    results = []
    procs = []

    def check(name, ok, detail=""):
        results.append(bool(ok))
        print(f"  {'ok  ' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail != "" else ""), flush=True)

    game = os.path.join(out, "game")
    os.makedirs(game, exist_ok=True)
    with open(os.path.join(out, "export.log"), "w") as log:
        subprocess.run([args.godot, "--headless", "--path", args.project, "--import"], stdout=log,
                       stderr=subprocess.STDOUT, timeout=300)
        r = subprocess.run([args.godot, "--headless", "--path", args.project, "--export-release", "Linux",
                            os.path.join(game, "practice.x86_64")], stdout=log, stderr=subprocess.STDOUT, timeout=600)
    check("the game exports", r.returncode == 0)
    loader = os.path.join(game, "revamp")
    shutil.copytree(os.path.join(args.project, "mods", "revamp"), loader, ignore=shutil.ignore_patterns("*.uid", "hookdemo"))
    with open(os.path.join(game, "override.cfg"), "w") as f:
        f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{loader}/loader.gd"\n')
    exe = os.path.join(game, "practice.x86_64")

    def launch(tag, game_args, bridge=True):
        """Starts a game (retrying while the admission command says not now). Returns (process, bridge port)."""
        port_file = os.path.join(out, f"{tag}.port")
        cmd = [exe, "--headless", "--", *game_args]
        if bridge:
            cmd += ["--revamp-bridge=0", f"--revamp-bridge-file={port_file}"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-l6-{tag}", "--", *cmd]
        for _ in range(40):
            if os.path.exists(port_file):
                os.remove(port_file)
            log = open(os.path.join(out, f"{tag}.log"), "w")
            proc = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, cwd=game)
            procs.append(proc)
            if not bridge:
                return proc, None
            end = time.time() + 90
            while time.time() < end and proc.poll() is None and not os.path.exists(port_file):
                time.sleep(0.2)
            if os.path.exists(port_file):
                time.sleep(0.2)
                with open(port_file) as f:
                    return proc, int(f.read().strip())
            code = proc.poll()
            if code != REFUSED:
                return proc, None
            time.sleep(15)
        return proc, None

    def finish(proc, timeout=30):
        try:
            return proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            proc.terminate()
            return proc.wait(timeout=30)

    def wait_for(fn, timeout=20.0):
        end = time.time() + timeout
        while time.time() < end:
            try:
                got = fn()
                if got:
                    return got
            except (RuntimeError, KeyError, TypeError):
                pass
            time.sleep(0.2)
        return None

    def game_log(tag):
        with open(os.path.join(out, f"{tag}.log"), errors="replace") as f:
            return f.read()

    try:
        # --- 1. alone ---------------------------------------------------------------------------------------------
        save = os.path.join(out, "save.json")
        proc, port = launch("single", ["--single", f"--save={save}"])
        check("alone: the bridge starts and says its port", port is not None, port)
        if port is None:
            raise SystemExit
        g = Bridge(port)
        ping = g.value("ping")
        check("alone: ping says the game, Godot and RevaMP",
              ping["game"] == "TLD Practice" and ping["godot"].startswith("4.8") and ping["revamp"] == "0.1.0",
              f"{ping['game']} {ping['version']}, Godot {ping['godot']}, RevaMP {ping['revamp']}")
        helps = g.value("help")
        check("alone: help lists the commands, a mod's own included", {"get", "set", "call", "hold", "beacon"} <= set(helps),
              len(helps))
        me = f"{PLAYERS}/1"
        on_floor = wait_for(lambda: g.value(f"call {me} is_on_floor"))
        check("alone: the player is in the world, on the ground", on_floor is True)

        p0 = g.value(f"get {me} global_position")
        t0 = time.time()
        g.value("hold forward 1.0")
        held = time.time() - t0
        p1 = g.value(f"get {me} global_position")
        walked = math.hypot(p1[0] - p0[0], p1[2] - p0[2])
        check("alone: hold forward 1 s walks about 5 m (the player's speed)", 3.5 < walked < 6.5 and 0.9 < held < 1.6,
              f"{walked:.2f} m, answered after {held:.2f} s")
        t0 = time.time()
        n = g.value("frames 60")
        check("alone: frames 60 answers after 60 physics frames", n == 60, f"{time.time() - t0:.2f} s")

        car = g.value(f"get {CAR} global_transform")
        o, side = car["origin"], car["basis"][0]
        g.value(f"call {me} teleport [{v3([o[i] + side[i] * 2.5 for i in range(3)])}]")
        g.value("frames 5")
        g.value("tap use")
        driving = wait_for(lambda: g.value(f"get {me} driving"), 5)
        check("alone: tap use gets into the car", driving == CAR, driving)
        c0 = g.value(f"get {CAR} global_position")
        g.value("hold forward 4")
        c1 = g.value(f"get {CAR} global_position")
        vel = g.value(f"get {CAR} linear_velocity")
        check("alone: hold forward 4 s drives the car", dist(c0, c1) > 20, f"{dist(c0, c1):.1f} m, {math.hypot(*vel):.1f} m/s")
        g.value("hold jump 5")
        vel = g.value(f"get {CAR} linear_velocity")
        check("alone: hold jump (the brake) stops it", math.hypot(*vel) < 1.0, f"{math.hypot(*vel):.2f} m/s")

        c_saved = g.value(f"get {CAR} global_position")
        g.value("tap save")
        saved = wait_for(lambda: os.path.exists(save), 5)
        check("alone: tap save writes the game's save", bool(saved))
        g.value("hold forward 3")
        c_on = g.value(f"get {CAR} global_position")
        g.value("tap load")
        g.value("frames 30")
        c_back = g.value(f"get {CAR} global_position")
        check("alone: drive on, tap load: the car is back where it was saved",
              dist(c_saved, c_on) > 10 and dist(c_saved, c_back) < 1.0,
              f"{dist(c_saved, c_on):.1f} m away, then {dist(c_saved, c_back):.2f} m")
        check("alone: loading took the player out of the car", g.value(f"get {me} driving") is None)

        bodies = g.value("bodies")["bodies"]
        check("alone: bodies has the car with its wheels", any(b["path"] == CAR and len(b.get("wheels", [])) == 4 for b in bodies))
        bad = [g("get /root/Nowhere position"), g("nosuchcommand"), g(f"call {CAR} nosuchmethod"),
               g(f"set {CAR} position Vector3(1, 2"), g(f"call {me} teleport Vector3(0, 0, 0)"), g("hold nosuchaction 1")]
        check("alone: bad commands answer with an error, the game goes on",
              all(not b["ok"] and b.get("error") for b in bad) and g.value("ping")["game"] == "TLD Practice",
              [b.get("error") for b in bad][:3])
        check("alone: a value goes in Godot's own format and comes back",
              g.value(f"set {CAR} mass 900.5") == 900.5 and g("get /root/Main/Car mass")["text"] == "900.5")

        h = Bridge(port)
        g.send("wait 1.5")
        t0 = time.time()
        other = h("ping")
        other_t = time.time() - t0
        waited = g.receive()
        both_t = time.time() - t0
        check("alone: two connections: one waits, the other answers meanwhile",
              other["ok"] and other_t < 0.5 and waited["ok"] and both_t >= 1.4, f"{other_t:.2f} s / {both_t:.2f} s")
        h.close()

        errors = g.value("errors")
        check("alone: no errors in the game", errors == [], [e.get("text") for e in errors][:3])
        bundle = g.value("bug driven through the bridge")
        check("alone: bug takes a report", bundle.endswith(".zip") and os.path.exists(bundle), os.path.basename(bundle))
        g.send("quit 0")
        g.close()
        check("alone: quit through the bridge ends the game", finish(proc) == 0)

        # --- 2. two players ---------------------------------------------------------------------------------------
        host, hport = launch("host", ["--host", f"--port={args.port}"])
        joiner, jport = launch("joiner", [f"--join=127.0.0.1", f"--port={args.port}"])
        check("two: both bridges start, on different ports", hport and jport and hport != jport, f"{hport} / {jport}")
        if hport and jport:
            hb, jb = Bridge(hport), Bridge(jport)
            jid = wait_for(lambda: jb.value("mp").get("id"), 30)
            joined = wait_for(lambda: jb.value(f"call {PLAYERS}/{jid} is_on_floor") and
                              hb.value(f"get {PLAYERS}/{jid} global_position"), 30)
            check("two: the joiner is in the host's world", bool(joined), jid)
            check("two: the host's mp lists the joiner", jid in hb.value("mp").get("peers", []))
            put = jb.value("beacon put #2060ff")
            seen = wait_for(lambda: [b for b in hb.value("beacon list") if b["owner"] == jid and b["colour"] == "#2060ff"], 10)
            check("two: the joiner's beacon command puts one down; the host sees it, blue, the joiner's",
                  put is True and bool(seen), seen[0]["name"] if seen else "")
            jb.value("hold forward 1.0")
            jb.value("frames 20")
            mine = jb.value(f"get {PLAYERS}/{jid} global_position")
            theirs = hb.value(f"get {PLAYERS}/{jid} global_position")
            check("two: the joiner walks; the host sees it where the joiner is", dist(mine, theirs) < 0.3,
                  f"{dist(mine, theirs):.3f} m apart")

            # Far from the origin (the game's floating origin, see notes/far-from-the-origin.md): world coordinates.
            def world(b, p):
                return b.value(f"call /root/Main world_of [Vector3({p[0]}, {p[1]}, {p[2]})]")

            def player_world(b):
                return world(b, b.value(f"get {PLAYERS}/{jid} global_position"))

            far = 5000000.0
            hb.value(f"call /root/Main go_world [2.0, {far}]")
            jb.value(f"call /root/Main go_world [4.0, {far + 3.0}]")
            jb.value("frames 30")
            jb.value("hold forward 1.0")
            jb.value("frames 20")
            mine, theirs = player_world(jb), player_world(hb)
            horigin, jorigin = hb.value("get /root/Main origin"), jb.value("get /root/Main origin")
            check("far: both 5000 km out; the host sees the joiner walk where the joiner is (world coordinates)",
                  mine and theirs and abs(mine[2] - far) < 50 and dist(mine, theirs) < 0.3 and horigin == jorigin,
                  f"{dist(mine, theirs):.3f} m apart, both at origin {horigin}")
            pin_at = jb.value("beacon pin")   # a mod's own object, not shared: it must move with the origin itself
            jorigin0 = jb.value("get /root/Main origin")
            jb.value(f"call /root/Main go_world [4.0, {far + 3000.0}]")
            jb.value("frames 30")
            jb.value("hold forward 1.0")
            jb.value("frames 20")
            mine, theirs = player_world(jb), player_world(hb)
            horigin, jorigin = hb.value("get /root/Main origin"), jb.value("get /root/Main origin")
            check("far: the joiner 3 km further on, with another origin; the host still sees it where it is",
                  dist(mine, theirs) < 0.3 and horigin != jorigin,
                  f"{dist(mine, theirs):.3f} m apart; origins {horigin} and {jorigin}")
            pins = jb.value("beacon pins")
            check("far: a mod's own object (origin_shifted) stays at its place in the world when the origin moves",
                  bool(pin_at) and bool(pins) and jorigin != jorigin0 and dist(pins[0], pin_at) < 0.001,
                  f"{dist(pins[0], pin_at) if pins and pin_at else -1:.4f} m off; origin {jorigin0} -> {jorigin}")
            jb.value("beacon put #20ff60")
            mine_b = wait_for(lambda: [b for b in jb.value("beacon list") if b["colour"] == "#20ff60"], 10)
            seen_b = wait_for(lambda: [b for b in hb.value("beacon list") if b["colour"] == "#20ff60"], 10)
            if mine_b and seen_b:
                bm, bh = world(jb, mine_b[0]["position"]), world(hb, seen_b[0]["position"])
                check("far: a mod's beacon put down there is in the same place on both (world coordinates)",
                      dist(bm, bh) < 0.05, f"{dist(bm, bh):.4f} m apart, {bm[2]:.1f} m down the road")
            else:
                check("far: a mod's beacon put down there is in the same place on both (world coordinates)", False,
                      f"joiner {bool(mine_b)}, host {bool(seen_b)}")
            jb.send("quit 0")
            hb.send("quit 0")
            jb.close()
            hb.close()
        check("two: both games end", finish(joiner) == 0 and finish(host) == 0)

        # --- 3. who can reach the bridge --------------------------------------------------------------------------
        proc, port = launch("reach", ["--single"])
        lan = None
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(("192.0.2.1", 9))   # no packet is sent; this only picks the outgoing address
            lan = s.getsockname()[0]
            s.close()
        except OSError:
            pass
        refused = None
        if lan and not lan.startswith("127.") and port:
            try:
                socket.create_connection((lan, port), timeout=3).close()
                refused = False
            except OSError:
                refused = True
        check("reach: the bridge can't be reached on the machine's network address", refused is True,
              "no network address to try" if refused is None else "")
        if port:
            Bridge(port).send("quit 0")
        finish(proc)

        res = os.path.join(out, "nobridge.json")
        proc, _ = launch("nobridge", ["--single", "--test=single", f"--results={res}", f"--save={out}/nobridge-save.json"],
                         bridge=False)
        code = finish(proc, 240)
        while code == REFUSED:
            time.sleep(15)
            proc, _ = launch("nobridge", ["--single", "--test=single", f"--results={res}"], bridge=False)
            code = finish(proc, 240)
        try:
            with open(res) as f:
                l1 = json.load(f)
        except (OSError, ValueError):
            l1 = {}
        check("reach: without --revamp-bridge there is no bridge", "bridge on" not in game_log("nobridge"))
        check("reach: ...and the game's own L1 checks pass with the loader in", code == 0 and l1.get("ok") is True,
              ", ".join(c["name"] for c in l1.get("checks", []) if not c["ok"]))
    except SystemExit:
        pass
    finally:
        for proc in procs:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    proc.kill()

    ok = all(results) and len(results) > 1
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
