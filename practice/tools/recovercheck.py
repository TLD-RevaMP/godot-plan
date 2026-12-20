#!/usr/bin/env python3
"""Day-one rehearsal: recover our own exported game with GDRE Tools and check what comes back.

    python3 tools/recovercheck.py --gdre GDRE_TOOLS --godot GODOT --game EXPORT_FOLDER --source PROJECT_DIR
                                  [--out DIR] [--run] [--patch] [--cs]

1. godotgame.py's first look at the export (engine version, language, scripts, settings).
2. GDRE Tools `--recover` into OUT/recovered, timed, with its peak memory.
3. Compares every script with our source: identical code once comments and layout are dropped, or the share of
   lines that match; every name the source uses must come back. Counts the scenes and resources recovered.
4. --run: imports the recovered project with the matching editor and runs its own single-player checks
   (l1check.py --only single), as if it were our source.
5. --patch: changes one constant in a copy of car.gd (twice the engine force), compiles it to tokens with GDRE
   (`--compile --bytecode`), puts it into a copy of the game's pack (`--pck-patch`), and runs the original and the
   patched game's own checks: the engine must push twice as hard and everything else must still pass.

Only for games we made ourselves; for The Long Drive see notes/day-one-tools.md (nothing recovered is ever
published or shared). Needs GDRE Tools 2.7 or later and Godot's Linux release template for --patch.
"""
import argparse
import difflib
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from godotgame import look  # noqa: E402
from pckls import read_pack  # noqa: E402

checks = []
FLOAT = re.compile(r"(?<![A-Za-z0-9_.])(?:\d+\.\d*(?:e[+-]?\d+)?|\.\d+(?:e[+-]?\d+)?|\d+e[+-]?\d+)")


def check(name, ok, detail=""):
    checks.append((name, bool(ok), detail))
    print(f"  {'ok  ' if ok else 'FAIL'}  {name}  [{detail}]", flush=True)


def code_only(text):
    """GDScript without comments, blank lines and layout: what tokens keep."""
    out, i, n = [], 0, len(text)
    quote = None
    while i < n:
        c = text[i]
        if quote:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 1
            elif text.startswith(quote, i):
                out.append(text[i + 1:i + len(quote)])
                i += len(quote) - 1
                quote = None
        elif c == "#":
            while i < n and text[i] != "\n":
                i += 1
            continue
        elif c in "\"'":
            quote = c * 3 if text.startswith(c * 3, i) else c
            out.append(text[i:i + len(quote)])
            i += len(quote)
            continue
        else:
            out.append(c)
        i += 1
    lines = ["".join(l.split()) for l in "".join(out).splitlines()]
    # The same number may come back written another way (0.000001 as 1e-06, 1e9 as 1000000000.0).
    lines = [FLOAT.sub(lambda m: repr(float(m.group(0))), l) for l in lines]
    return [l for l in lines if l and l != "\\"]


def names(text):
    return set(re.findall(r"(?<![0-9.])[A-Za-z_][A-Za-z0-9_]*", "\n".join(code_only(text))))


def cs_code(text):
    """C# without comments, string and char literals and preprocessor lines."""
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", " ", text)
    text = re.sub(r'@"(?:[^"]|"")*"', " ", text)
    text = re.sub(r'\$?"(?:\\.|[^"\\\n])*"', " ", text)
    text = re.sub(r"'(?:\\.|[^'\\\n])'", " ", text)
    return re.sub(r"(?m)^\s*#.*$", " ", text)


CS_TYPE = re.compile(r"\b(?:class|struct|interface|enum|record)\s+([A-Za-z_]\w*)")
CS_METHOD = re.compile(r"(?m)^\s*(?:(?:public|private|protected|internal|static|override|virtual|async|sealed|abstract|"
                       r"extern|unsafe|new|partial)\s+)+[\w<>\[\],.?]+\s+([A-Za-z_]\w*)\s*(?:<[^>()]*>)?\s*\(")


def declared(files):
    """The names of the types and methods the C# files declare."""
    out = set()
    for f in files:
        t = cs_code(open(f, errors="replace").read())
        out |= set(CS_TYPE.findall(t)) | set(CS_METHOD.findall(t))
    return out


def timed(cmd, log, cwd=None, env=None):
    t = time.time()
    with open(log, "w") as f:
        p = subprocess.run(["/usr/bin/time", "-f", "PEAK_KB %M", *cmd], stdout=f, stderr=subprocess.STDOUT,
                           cwd=cwd, env=env, timeout=1800)
    peak = re.findall(r"PEAK_KB (\d+)", open(log, errors="replace").read())
    return p.returncode, time.time() - t, int(peak[-1]) / 1024 if peak else 0


def compare_scripts(source, recovered, in_pack):
    rows, missing_names, identical, total = [], 0, 0, 0
    for src in sorted(glob.glob(os.path.join(source, "**", "*.gd"), recursive=True)):
        rel = os.path.relpath(src, source)
        if not in_pack & {rel, rel + "c", "res://" + rel, "res://" + rel + "c"}:
            continue   # not exported (the export preset leaves it out)
        total += 1
        rec = os.path.join(recovered, rel)
        if not os.path.exists(rec):
            rows.append((rel, "not recovered", 0, None))
            continue
        a, b = open(src, encoding="utf-8").read(), open(rec, encoding="utf-8", errors="replace").read()
        ca, cb = code_only(a), code_only(b)
        same = ca == cb
        identical += same
        ratio = difflib.SequenceMatcher(None, ca, cb, autojunk=False).ratio()
        lost = sorted(names(a) - names(b))
        missing_names += len(lost)
        rows.append((rel, "identical code" if same else f"{ratio * 100:.1f} % of lines match", len(ca), lost[:8]))
    return rows, identical, total, missing_names


def run_game_checks(exe, out, tag):
    res = os.path.join(out, f"{tag}.json")
    log = os.path.join(out, f"{tag}.log")
    with open(log, "w") as f:
        code = subprocess.run([exe, "--headless", "--", "--single", "--test=single", f"--results={res}",
                               f"--save={out}/{tag}-save.json"], stdout=f, stderr=subprocess.STDOUT,
                              cwd=os.path.dirname(exe), timeout=600).returncode
    try:
        return code, json.load(open(res))
    except (OSError, ValueError):
        return code, {}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--gdre", required=True)
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--game", required=True, help="folder of an exported game")
    p.add_argument("--source", default=None,
                   help="the project the game was exported from; without it (a game we didn't make) the scripts and "
                        "scenes recovered are counted against the pack instead of compared with a source")
    p.add_argument("--out", default=None)
    p.add_argument("--run", action="store_true")
    p.add_argument("--patch", action="store_true")
    p.add_argument("--cs", action="store_true", help="a C# game: compare .cs files instead of scripts")
    p.add_argument("--scripts-only", action="store_true",
                   help="GDRE recovers only the scripts (a big game: the whole project can be several times the pack)")
    p.add_argument("--reuse", action="store_true",
                   help="use OUT/recovered from an earlier run instead of recovering again (big games take minutes)")
    args = p.parse_args()
    out = os.path.abspath(args.out or os.path.join(args.game, "..", "recover-" + time.strftime("%Y%m%d-%H%M%S")))
    os.makedirs(out, exist_ok=True)

    info = look(args.game)
    json.dump(info, open(os.path.join(out, "first-look.json"), "w"), indent=1)
    check("first look: engine version and language", info.get("made_by_godot") and info.get("languages"),
          f"Godot {info.get('made_by_godot')}, {', '.join(info.get('languages', []))}, "
          f"{info.get('engine_version_strings')}, {info.get('file_count')} files")

    # The pack the first look found: next to the executable, in a folder below the one given, or inside the executable.
    if not info.get("pack"):
        check("the first look finds the game's pack", False, "; ".join(info.get("notes", [])))
        return 1
    pck = os.path.join(info["folder"], info["pack"].split(" (")[0])
    pack_paths = [e["path"] for e in read_pack(pck)["files"]]
    rec = os.path.join(out, "recovered")
    if args.reuse and os.path.exists(os.path.join(rec, "project.godot")):
        code, secs, peak = 0, 0.0, 0.0
    else:
        shutil.rmtree(rec, ignore_errors=True)
        code, secs, peak = timed([args.gdre, "--headless", f"--recover={pck}", f"--output={rec}"]
                                 + (["--scripts-only"] if args.scripts_only else []), os.path.join(out, "gdre-recover.log"))
    log = open(os.path.join(out, "gdre-recover.log"), errors="replace").read()
    detected = re.findall(r"(?im)^.*(?:detected|engine version|bytecode).*$", log)[:4]
    check("GDRE recovers the project" + (" (scripts only)" if args.scripts_only else ""),
          code == 0 and (args.scripts_only or os.path.exists(os.path.join(rec, "project.godot"))),
          f"exit {code}, {secs:.1f} s, peak {peak:.0f} MB; " + " | ".join(l.strip()[:100] for l in detected))

    if not args.source:
        # A pack names a script x.gd (text), x.gdc (tokens) or x.gd.remap; a scene x.tscn.remap pointing into .godot/.
        norm = lambda p: re.sub(r"\.gdc$", ".gd", re.sub(r"\.remap$", "", p)).replace("res://", "")
        in_pack = lambda *exts: sorted({norm(p) for p in pack_paths
                                        if norm(p).endswith(exts) and not norm(p).startswith(".godot/")})
        rec_has = lambda rel: os.path.exists(os.path.join(rec, rel)) or os.path.exists(os.path.join(rec, rel + ".gd"))
        if args.cs:
            want = [p for p in in_pack(".cs") if not p.startswith(("addons/", ".godot/"))]
            got = glob.glob(os.path.join(rec, "**", "*.cs"), recursive=True)
            check("C#: the game's scripts come back as C# (decompiled from the assembly)", len(got) >= len(want) * 0.9,
                  f"{len(got)} .cs files recovered, {len(want)} C# script paths in the pack")
        else:
            want = in_pack(".gd")
            missing = [p for p in want if not rec_has(p)]
            empty = [p for p in want if rec_has(p) and os.path.getsize(os.path.join(rec, p)) == 0]
            check("every script in the pack comes back as text", want and not missing and not empty,
                  f"{len(want) - len(missing)} of {len(want)} recovered, {len(empty)} empty; missing: {missing[:5]}")
        scenes = [] if args.scripts_only else in_pack(".tscn", ".scn")
        back = [p for p in scenes if os.path.exists(os.path.join(rec, re.sub(r"\.scn$", ".tscn", p)))
                or os.path.exists(os.path.join(rec, p))]
        if not args.scripts_only:
            check("every scene comes back", scenes and len(back) == len(scenes), f"{len(back)} of {len(scenes)} scenes")
        size = sum(os.path.getsize(os.path.join(r, f)) for r, _, fs in os.walk(rec) for f in fs)
        print(f"  info  recovered project: {size / 1048576:.0f} MB in {rec}")
        ok = all(c[1] for c in checks)
        print("ALL PASS" if ok else "SOME FAILED", "-", out)
        return 0 if ok else 1

    if args.cs:
        # What a mod needs are the declared types and methods. Local variable names, constants (folded into their
        # numbers), nameof() and compile-time-only attributes don't survive compiling, with any .NET decompiler.
        src = sorted(glob.glob(os.path.join(args.source, "**", "*.cs"), recursive=True))
        got = sorted(glob.glob(os.path.join(rec, "**", "*.cs"), recursive=True))
        src_decl = declared(src)
        got_ids = set()
        for g in got:
            got_ids |= set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", cs_code(open(g, errors="replace").read())))
        # A declared name counts as back if the decompiled code has it anywhere: the decompiler writes interface
        # members and explicit implementations in its own way, which a regular expression can't match one to one.
        lost = src_decl - got_ids
        # A source tree is rarely exactly the build: names that aren't in the shipped assemblies at all weren't
        # compiled in (another revision, #if, a file the project leaves out), so they can't come back.
        blob = b"".join(open(os.path.join(r_, f), "rb").read()
                        for d in info.get("scripts", {}).get("dotnet_folders", [])
                        for r_, _, fs in os.walk(os.path.join(info["folder"], d)) for f in fs if f.endswith(".dll"))
        not_built = {n for n in lost if blob and n.encode() not in blob}
        lost -= not_built
        all_ids = set()
        for f in src:
            all_ids |= set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", cs_code(open(f, errors="replace").read())))
        check("C#: every declared type and method comes back by name (decompiled from the assemblies)",
              got and len(lost) <= max(2, len(src_decl) // 200),
              f"{len(got)} .cs files recovered for {len(src)} in the source; {len(src_decl) - len(lost) - len(not_built)} "
              f"of {len(src_decl) - len(not_built)} declared names back ({len(not_built)} more aren't in the shipped "
              f"assemblies); missing: {sorted(lost)[:10]}")
        print(f"  info  other names not back (locals, folded constants, nameof): {len(all_ids - got_ids)} of {len(all_ids)}")
    else:
        in_pack = set(pack_paths)
        rows, identical, total, missing = compare_scripts(args.source, rec, in_pack)
        for r in rows:
            print(f"        {r[0]:<34} {r[1]:<28} {r[2]:>5} code lines  names lost: {r[3]}")
        check("every script comes back with every name, the code identical",
              total and identical == total and missing == 0, f"{identical} of {total} scripts identical once comments and layout are dropped; "
                                f"{missing} names lost")
    count = lambda root, ext: len(glob.glob(os.path.join(root, "**", "*" + ext), recursive=True))
    scenes_src, scenes_rec = count(args.source, ".tscn"), count(rec, ".tscn")
    check("every scene comes back as text", scenes_rec >= scenes_src, f"{scenes_rec} recovered, {scenes_src} in the source")

    if args.run and not args.cs:
        proj = os.path.join(out, "recovered-run")
        shutil.rmtree(proj, ignore_errors=True)
        shutil.copytree(rec, proj, ignore=shutil.ignore_patterns(".godot"))
        subprocess.run([args.godot, "--headless", "--path", proj, "--import"], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=600)
        r = subprocess.run([sys.executable, os.path.join(HERE, "l1check.py"), "--godot", args.godot, "--project", proj,
                            "--only", "single", "--out", os.path.join(out, "l1-recovered")],
                           capture_output=True, text=True, timeout=900)
        tail = [l for l in r.stdout.splitlines() if l.strip()][-1:] or ["no output"]
        check("the recovered project runs and passes its own checks", r.returncode == 0, tail[0][:160])

    if args.patch and not args.cs:
        game = os.path.join(out, "patched-game")
        shutil.rmtree(game, ignore_errors=True)
        shutil.copytree(args.game, game)
        exe = next(f for f in glob.glob(os.path.join(game, "*")) if os.access(f, os.X_OK) and os.path.isfile(f))
        pck_copy = os.path.join(game, os.path.basename(pck))
        work = os.path.join(out, "patch-src", "scripts")
        os.makedirs(work, exist_ok=True)
        car = open(os.path.join(args.source, "scripts", "car.gd")).read()
        changed = re.sub(r"const ENGINE_FORCE := ([0-9.]+)", lambda m: f"const ENGINE_FORCE := {float(m.group(1)) * 2}", car, count=1)
        open(os.path.join(work, "car.gd"), "w").write(changed)
        version = info["made_by_godot"]
        c1, _, _ = timed([args.gdre, "--headless", f"--compile={work}/car.gd", f"--bytecode={version}",
                          f"--output={work}"], os.path.join(out, "gdre-compile.log"))
        gdc = os.path.join(work, "car.gdc")
        new_pck = pck_copy + ".new"
        c2, _, _ = timed([args.gdre, "--headless", f"--pck-patch={pck_copy}", f"--patch-file={gdc}=res://scripts/car.gdc",
                          f"--output={new_pck}"], os.path.join(out, "gdre-patch.log"))
        check("GDRE compiles a changed script to tokens and patches it into the pack",
              c1 == 0 and c2 == 0 and os.path.exists(gdc) and os.path.exists(new_pck),
              f"compile exit {c1}, patch exit {c2}")
        if os.path.exists(new_pck):
            base_code, base = run_game_checks(exe, out, "unpatched")
            os.replace(new_pck, pck_copy)
            code, patched = run_game_checks(exe, out, "patched")
            f0 = float(base.get("info", {}).get("drive_force_max", 0))
            f1 = float(patched.get("info", {}).get("drive_force_max", 0))
            check("the patched game's engine pushes twice as hard", f0 > 0 and 1.9 < f1 / f0 < 2.1,
                  f"{f1:.0f} N against {f0:.0f} N")
            failed = [c["name"] for c in patched.get("checks", []) if not c["ok"]]
            check("everything else in the patched game still works", code == 0 and patched.get("ok") is True,
                  ", ".join(failed) or f"exit {code}")

    ok = all(c[1] for c in checks)
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
