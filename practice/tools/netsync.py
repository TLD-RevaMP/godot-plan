#!/usr/bin/env python3
"""How another machine's car and player look in the practice game, under lag, jitter and loss: a host and a joiner,
headless on this one machine, talk through a small UDP proxy of our own that delays, shuffles and drops packets.
The host drives the car, weaving; the joiner walks in circles. Both record where everything is, every frame they
draw, with the same clock (one machine), and the copies are compared with their owners' own records.

    python3 tools/netsync.py [--conditions clean:0:0:0,lan:30:10:0,bad:120:40:3] [--smoothing off,on]
                             [--send-hz 0] [--delay-ms 100] [--seconds 20] [--physics jolt] [--wheels engine]
                             [--port 27170] [--admit CMD]

A condition is name:delay_ms:jitter_ms:loss_percent, each way. Smoothing on is NetSmooth (scripts/net_smooth.gd:
show where it was --delay-ms ago, between the states around then); off is the game as before (each packet sets the
position). --send-hz 0 sends every drawn frame (Godot's default). Prints, per run and copy: the error against where
the owner really had it at that moment, the delay that fits the copy best and the error left at that delay (the
copy's shape, not its lag), frames where the copy stood still while the owner moved, its biggest jump in one frame,
and the bytes per second each way. Standard library only.
"""
import argparse
import bisect
import heapq
import json
import math
import os
import random
import select
import shlex
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from physicscheck import PRACTICE, copy_project  # noqa: E402

REFUSED = 75


class Proxy(threading.Thread):
    """UDP between the joiner (who sends to `listen`) and the host (at `target`), with a delay, jitter and loss each
    way. One upstream socket per joiner address, as a NAT would."""

    def __init__(self, listen, target, delay_ms, jitter_ms, loss_pct, seed=1):
        super().__init__(daemon=True)
        self.down = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.down.bind(("127.0.0.1", listen))
        self.target = ("127.0.0.1", target)
        self.delay = delay_ms / 1000.0
        self.jitter = jitter_ms / 1000.0
        self.loss = loss_pct / 100.0
        self.rng = random.Random(seed)
        self.ups = {}          # joiner address -> upstream socket
        self.back = {}         # upstream socket -> joiner address
        self.queue = []        # (due, n, socket, data, address)
        self.n = 0
        self.bytes = {"to_host": 0, "to_joiner": 0}
        self.packets = {"to_host": 0, "to_joiner": 0, "dropped": 0}
        self.stop = False
        self.started = time.monotonic()

    def _later(self, sock, data, addr, way):
        self.bytes[way] += len(data) + 28      # with the IP and UDP headers
        self.packets[way] += 1
        if self.rng.random() < self.loss:
            self.packets["dropped"] += 1
            return
        due = time.monotonic() + max(0.0, self.delay + self.rng.uniform(-self.jitter, self.jitter))
        self.n += 1
        heapq.heappush(self.queue, (due, self.n, sock, data, addr))

    def run(self):
        while not self.stop:
            now = time.monotonic()
            while self.queue and self.queue[0][0] <= now:
                _, _, sock, data, addr = heapq.heappop(self.queue)
                try:
                    sock.sendto(data, addr)
                except OSError:
                    pass
            wait = min(0.005, max(0.0, self.queue[0][0] - now)) if self.queue else 0.005
            ready, _, _ = select.select([self.down, *self.back], [], [], wait)
            for s in ready:
                data, addr = s.recvfrom(65536)
                if s is self.down:
                    up = self.ups.get(addr)
                    if up is None:
                        up = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                        up.bind(("127.0.0.1", 0))
                        self.ups[addr] = up
                        self.back[up] = addr
                    self._later(up, data, self.target, "to_host")
                else:
                    self._later(self.down, data, self.back[s], "to_joiner")

    def rates(self):
        secs = max(1e-6, time.monotonic() - self.started)
        return {k: round(v / secs) for k, v in self.bytes.items()}


def track(rows, name):
    pts = sorted((r[0], r[2], r[3], r[4]) for r in rows if r[1] == name)
    return [p[0] for p in pts], [p[1:] for p in pts]


def at(ts, ps, t):
    i = bisect.bisect_left(ts, t)
    if i <= 0 or i >= len(ts):
        return None
    a, b = ts[i - 1], ts[i]
    f = (t - a) / (b - a) if b > a else 0.0
    return tuple(ps[i - 1][k] + (ps[i][k] - ps[i - 1][k]) * f for k in range(3))


def compare(copy_rows, truth_rows, name):
    """The copy of `name` (one machine's record) against its owner's record."""
    tt, tp = track(truth_rows, name)
    ct, cp = track(copy_rows, name)
    if len(tt) < 10 or len(ct) < 10:
        return {}

    def speed(t):
        a, b = at(tt, tp, t - 0.05), at(tt, tp, t + 0.05)
        return math.dist(a, b) / 0.1 if a and b else 0.0
    moving = [i for i, t in enumerate(ct) if speed(t) > 0.5]
    if len(moving) < 10:
        return {"moving_frames": len(moving)}

    def errors(d):
        out = []
        for i in moving:
            tr = at(tt, tp, ct[i] - d)
            if tr:
                out.append(math.dist(cp[i], tr))
        return out
    e0 = sorted(errors(0.0))
    best = min(range(0, 501, 5), key=lambda ms: sum(errors(ms / 1000.0)) / max(1, len(errors(ms / 1000.0))))
    eb = sorted(errors(best / 1000.0))
    stalls = 0
    jump = 0.0
    for i in moving:
        if i == 0:
            continue
        a, b = at(tt, tp, ct[i - 1] - best / 1000.0), at(tt, tp, ct[i] - best / 1000.0)
        step = math.dist(cp[i - 1], cp[i])
        jump = max(jump, step)
        if a and b and math.dist(a, b) > 0.01 and step < 0.1 * math.dist(a, b):
            stalls += 1
    return {"moving_frames": len(moving), "error_mean_m": round(sum(e0) / len(e0), 3),
            "error_p95_m": round(e0[int(len(e0) * 0.95)], 3), "fits_delay_ms": best,
            "error_at_fit_mean_m": round(sum(eb) / len(eb), 3), "error_at_fit_p95_m": round(eb[int(len(eb) * 0.95)], 3),
            "still_frames_pct": round(100.0 * stalls / len(moving), 1), "biggest_jump_m": round(jump, 3)}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--conditions", default="clean:0:0:0,lan:30:10:0,bad:120:40:3")
    p.add_argument("--smoothing", default="off,on")
    p.add_argument("--send-hz", default="0")
    p.add_argument("--delay-ms", type=int, default=100)
    p.add_argument("--seconds", type=float, default=20.0)
    p.add_argument("--physics", default="jolt")
    p.add_argument("--wheels", default="engine")
    p.add_argument("--port", type=int, default=27170)
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    base = os.path.join(PRACTICE, "build", "netsync-" + time.strftime("%Y%m%d-%H%M%S"))
    os.makedirs(base)
    table = []
    ok = True
    for smoothing in args.smoothing.split(","):
        for hz in args.send_hz.split(","):
            variant = f"smooth-{smoothing}-hz{hz}"
            project = os.path.join(base, variant, "practice")
            copy_project(PRACTICE, project, args.physics, args.wheels)
            with open(os.path.join(project, "project.godot"), "a") as f:
                f.write(f'net/smoothing={"true" if smoothing == "on" else "false"}\nnet/send_hz={hz}\n'
                        f'net/delay_ms={args.delay_ms}\n')
            subprocess.run([args.godot, "--headless", "--path", project, "--import"], stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=300)
            for cond in args.conditions.split(","):
                name, delay, jitter, loss = cond.split(":")
                out = os.path.join(base, variant, name)
                os.makedirs(out)
                proxy = Proxy(args.port + 1, args.port, float(delay), float(jitter), float(loss))

                def game(role, extra, log):
                    cmd = [args.godot, "--headless", "--path", project, "--", *extra, "--test=netsync",
                           f"--results={out}/{role}.json", f"--netsync-seconds={args.seconds}"]
                    if args.admit:
                        cmd = [*shlex.split(args.admit), f"practice-netsync-{role}", "--", *cmd]
                    return subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
                while True:
                    with open(os.path.join(out, "host.log"), "w") as hl, open(os.path.join(out, "joiner.log"), "w") as jl:
                        host = game("host", ["--host", f"--port={args.port}", f"--save={out}/save.json"], hl)
                        time.sleep(3.0)
                        proxy.started = time.monotonic()
                        if not proxy.is_alive():
                            proxy.start()
                        joiner = game("joiner", ["--join=127.0.0.1", f"--port={args.port + 1}"], jl)
                        try:
                            hcode = host.wait(timeout=args.seconds + 120)
                            jcode = joiner.wait(timeout=60)
                        except subprocess.TimeoutExpired:
                            host.kill()
                            joiner.kill()
                            hcode, jcode = -1, -1
                    if REFUSED not in (hcode, jcode):
                        break
                    for pr in (host, joiner):
                        if pr.poll() is None:
                            pr.kill()
                    time.sleep(20)
                rates = proxy.rates()
                proxy.stop = True
                proxy.join(2)
                for sock in [proxy.down, *proxy.back]:
                    sock.close()
                packets = dict(proxy.packets)
                res = {}
                for role in ("host", "joiner"):
                    try:
                        with open(f"{out}/{role}.json") as f:
                            res[role] = json.load(f)
                    except (OSError, ValueError):
                        res[role] = {}
                hn = res["host"].get("info", {}).get("netsync", {})
                jn = res["joiner"].get("info", {}).get("netsync", {})
                run_ok = hcode == 0 and jcode == 0 and bool(hn) and bool(jn)
                ok &= run_ok
                row = {"variant": variant, "condition": cond, "exit": [hcode, jcode], "bytes_per_s": rates,
                       "packets": packets}
                if hn and jn:
                    row["car on the joiner"] = compare(jn["rows"], hn["rows"], "car")
                    row["host's player on the joiner"] = compare(jn["rows"], hn["rows"], hn["me"])
                    row["joiner's player on the host"] = compare(hn["rows"], jn["rows"], jn["me"])
                table.append(row)
                print(json.dumps(row), flush=True)
                with open(os.path.join(out, "compare.json"), "w") as f:
                    json.dump(row, f, indent=1)
    print()
    cols = ["error_mean_m", "error_p95_m", "fits_delay_ms", "error_at_fit_mean_m", "still_frames_pct", "biggest_jump_m"]
    print("| run | copy | " + " | ".join(cols) + " | bytes/s to joiner | to host |")
    print("| --- | --- |" + " --- |" * len(cols) + " --- | --- |")
    for row in table:
        for copy in ("car on the joiner", "host's player on the joiner", "joiner's player on the host"):
            c = row.get(copy, {})
            print(f"| {row['variant']} {row['condition'].split(':')[0]} | {copy} | "
                  + " | ".join(str(c.get(k, "")) for k in cols)
                  + f" | {row['bytes_per_s']['to_joiner']} | {row['bytes_per_s']['to_host']} |")
    print()
    print("ALL RAN" if ok else "SOME RUNS FAILED", "-", base)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
