#!/usr/bin/env python3
"""What a finished Godot game ships, and whether RevaMP's loader still gets in: the practice game exported in each
way Godot offers for scripts and packs.

    python3 tools/exportcheck.py [--enc-template FILE --key-file FILE] [--godot PATH] [--admit CMD] [--out DIR]

Variants: scripts as text, as binary tokens, as compressed binary tokens (Godot's default); the pack embedded in the
executable; and, with a release template built with a PCK encryption key (--enc-template, --key-file: Godot's
"Compiling with PCK encryption key"), the pack encrypted with its directory readable or encrypted too. For each it
lists what the pack holds (tools/pckls.py) and runs the game with RevaMP's loader and the hookdemo mod (as L2b
does): are the scripts rebuilt and hooked? Then it compares the game's own scripts with what the loader made of
their tokens. Exit code 0 when the loader works in every variant. Standard library only.
"""
import argparse
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import physicscheck  # noqa: E402
import pckls  # noqa: E402

REFUSED = 75
VARIANTS = [  # name, preset keys, preset options, needs the encryption template
    ("text", {"script_export_mode": "0"}, {}, False),
    ("tokens", {"script_export_mode": "1"}, {}, False),
    ("compressed", {"script_export_mode": "2"}, {}, False),
    ("embedded", {"script_export_mode": "2"}, {"binary_format/embed_pck": "true"}, False),
    ("encrypted", {"script_export_mode": "2", "encrypt_pck": "true", "encryption_include_filters": '"*"'}, {}, True),
    ("encrypted-dir", {"script_export_mode": "2", "encrypt_pck": "true", "encrypt_directory": "true",
                       "encryption_include_filters": '"*"'}, {}, True),
]


def set_preset(path, keys, options, template):
    """Preset 0 of export_presets.cfg with these keys (its own section) and options (its .options section)."""
    text = open(path).read()
    head, rest = text.split("[preset.0.options]", 1)
    opts, tail = (rest.split("[preset.1]", 1) + [""])[:2]
    for k, v in keys.items():
        if re.search(rf"(?m)^{re.escape(k)}=", head):
            head = re.sub(rf"(?m)^{re.escape(k)}=.*$", f"{k}={v}", head)
        else:
            head = head.rstrip("\n") + f"\n{k}={v}\n\n"
    options = dict(options)
    if template:
        options["custom_template/release"] = f'"{template}"'
    for k, v in options.items():
        if re.search(rf"(?m)^{re.escape(k)}=", opts):
            opts = re.sub(rf"(?m)^{re.escape(k)}=.*$", lambda m: f"{k}={v}", opts)
        else:
            opts = "\n" + f"{k}={v}" + opts
    with open(path, "w") as f:
        f.write(head + "[preset.0.options]" + opts + ("[preset.1]" + tail if tail else ""))


IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def code_part(line):
    """A line without its comment and string contents (roughly: enough to compare names)."""
    out, quote, i = "", "", 0
    while i < len(line):
        c = line[i]
        if quote:
            if c == "\\":
                i += 2
                continue
            if c == quote:
                quote = ""
        elif c in "\"'":
            quote = c
        elif c == "#":
            break
        else:
            out += c
        i += 1
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    p.add_argument("--project", default=os.path.dirname(HERE))
    p.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "build", "export-" + time.strftime("%Y%m%d-%H%M%S")))
    p.add_argument("--template", default="", help="the release template for the unencrypted variants")
    p.add_argument("--enc-template", default="")
    p.add_argument("--key-file", default="")
    p.add_argument("--only", default="")
    p.add_argument("--admit", default=os.environ.get("ADMIT", ""))
    args = p.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, ".gdignore"), "a").close()
    proj = os.path.join(out, "practice")
    physicscheck.copy_project(os.path.abspath(args.project), proj, "godot", "vehicle", True, "")
    subprocess.run([args.godot, "--headless", "--path", proj, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, timeout=300)
    key = open(args.key_file).read().strip() if args.key_file else ""
    ok = True
    rows = []
    for name, keys, options, enc in VARIANTS:
        if args.only and name not in args.only.split(","):
            continue
        if enc and not (args.enc_template and key):
            print(f"== {name}: skipped (needs --enc-template and --key-file)")
            continue
        game = os.path.join(out, name)
        shutil.rmtree(game, ignore_errors=True)
        os.makedirs(game)
        set_preset(os.path.join(proj, "export_presets.cfg"), keys, options,
                   os.path.abspath(args.enc_template) if enc else args.template)
        exe = os.path.join(game, "practice.x86_64")
        env = dict(os.environ)
        if enc:
            env["GODOT_SCRIPT_ENCRYPTION_KEY"] = key
        with open(os.path.join(out, f"{name}-export.log"), "w") as log:
            r = subprocess.run([args.godot, "--headless", "--path", proj, "--export-release", "Linux", exe],
                               stdout=log, stderr=subprocess.STDOUT, timeout=600, env=env)
        if r.returncode != 0 or not os.path.exists(exe):
            print(f"== {name}: export FAILED, see {name}-export.log")
            ok = False
            continue
        pck = os.path.join(game, "practice.pck")
        info = pckls.read_pack(pck if os.path.exists(pck) else exe)
        kinds = {}
        for e in info["files"]:
            kinds[e["kind"]] = kinds.get(e["kind"], 0) + 1
        sizes = {f: os.path.getsize(os.path.join(game, f)) for f in os.listdir(game)}
        # RevaMP's loader with the hookdemo mod, as players would have it.
        loader = os.path.join(game, "revamp")
        shutil.copytree(os.path.join(proj, "mods", "revamp"), loader, ignore=shutil.ignore_patterns("*.uid", "beacon", "worldnow"))
        with open(os.path.join(game, "override.cfg"), "w") as f:
            f.write(f'[autoload_prepend]\n\nRevaMPLoader="*{loader}/loader.gd"\n')
        cmd = [exe, "--headless", "--", "--single", "--test=single", f"--results={out}/{name}.json",
               f"--save={out}/{name}-save.json"]
        if args.admit:
            cmd = [*shlex.split(args.admit), f"practice-export-{name}", "--", *cmd]
        home = os.path.join(out, "home")   # the game's user:// goes here, not into the real home
        with open(os.path.join(out, f"{name}.log"), "w") as log:
            while True:
                code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=600, cwd=game,
                                      env=dict(os.environ, XDG_DATA_HOME=home)).returncode
                if code != REFUSED:
                    break
                time.sleep(20)
        text = open(os.path.join(out, f"{name}.log")).read()
        hooked = "[revamp] rebuilt 2 scripts" in text and "[revamp] active: 2 of 2" in text and \
            "[practice] [hooked] Playing alone" in text
        left = [f for _, _, fs in os.walk(home) for f in fs if f.startswith("rebuilt-")]
        hooked &= not left   # the loader removes the game's rebuilt code when the game ends
        passed = code == 0 and hooked
        ok &= passed
        rows.append((name, info, kinds, sizes, hooked, code))
        print(f"== {name}: {'PASS' if passed else 'FAIL'} (exit {code}, loader {'hooked the game' if hooked else 'did NOT hook it'})")
        print(f"   pack: format {info['format']}, {info['file_count']} files, directory "
              f"{'encrypted' if info['directory_encrypted'] else 'readable'}; {kinds}")
        print("   files: " + ", ".join(f"{f} {s // 1024} KiB" for f, s in sorted(sizes.items()) if f != "revamp"))

    # What the loader makes of the tokens, against the game's own scripts: rebuild every script once, keep the zip.
    if not args.only or "compressed" in args.only:
        game = os.path.join(out, "compressed")
        exe = os.path.join(game, "practice.x86_64")
        home = os.path.join(out, "home")   # the game's user:// goes here, not into the real home
        os.makedirs(home, exist_ok=True)
        env = dict(os.environ, XDG_DATA_HOME=home)
        cmd = [exe, "--headless", "--", "--single", "--test=single", "--revamp-rebuild-all", "--revamp-keep-rebuilt",
               f"--results={out}/rebuild.json", f"--save={out}/rebuild-save.json"]
        if args.admit:
            cmd = [*shlex.split(args.admit), "practice-export-rebuild", "--", *cmd]
        with open(os.path.join(out, "rebuild.log"), "w") as log:
            while subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=600, cwd=game, env=env).returncode == REFUSED:
                time.sleep(20)
        zips = []
        for root, _, files in os.walk(home):
            zips += [os.path.join(root, f) for f in files if f.startswith("rebuilt-") and f.endswith(".zip")]
        if not zips:
            print("no rebuilt scripts found")
            ok = False
        else:
            print("\n| script | lines | comment lines | lines rebuilt | names missing from the rebuilt text |")
            print("| --- | --- | --- | --- | --- |")
            with zipfile.ZipFile(sorted(zips)[-1]) as z:
                for zi in sorted(z.namelist()):
                    if not zi.endswith(".gd"):
                        continue
                    rebuilt = z.read(zi).decode()
                    orig = open(os.path.join(proj, zi)).read()
                    olines = orig.splitlines()
                    comments = sum(1 for l in olines if l.strip().startswith("#"))
                    names = set(IDENT.findall("\n".join(code_part(l) for l in olines)))
                    rnames = set(IDENT.findall("\n".join(code_part(l) for l in rebuilt.splitlines())))
                    missing = sorted(names - rnames)
                    print(f"| {zi} | {len(olines)} | {comments} | {len(rebuilt.splitlines())} | "
                          f"{', '.join(missing) if missing else 'none'} |")
                    ok &= not missing
                with open(os.path.join(out, "rebuilt-main.gd"), "w") as f:
                    f.write(z.read("scripts/main.gd").decode())
    print()
    print("ALL PASS" if ok else "SOME FAILED", "-", out)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
