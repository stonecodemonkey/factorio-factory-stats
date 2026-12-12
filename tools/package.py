"""Build the release zip: dist/<name>_<version>.zip. Adapted from Railnet Health's.

    python tools/package.py            a release: stops without a thumbnail
    python tools/package.py --draft    the same zip without the thumbnail check, to try it

The zip holds the mod folder as <name>_<version>/, without the development
tools: devtools.lua is replaced by a stub that returns {} (control.lua then
registers no commands and times nothing), and the modules only it loads are
left out. The script stops if the result would not load: a shipped file
requiring a left-out module, a Lua syntax error, a changelog whose newest
version is not the one in info.json, or (unless --draft) a missing thumbnail.
"""
import json
import pathlib
import re
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "factory-stats"
DIST = ROOT / "dist"

# Development-only modules (all loaded through devtools.lua).
DEV_MODULES = {"kit", "scenes", "probe", "stress", "stats/report", "perfcheck"}
DEVTOOLS = "devtools"
# Not nil: require turns a nil result into true. control.lua treats a table
# without hooks as no dev tools.
STUB = "-- Development tools are not part of a release build.\nreturn {}\n"


def fail(message: str) -> None:
    print("package: " + message)
    sys.exit(1)


def main() -> int:
    draft = "--draft" in sys.argv[1:]
    info = json.loads((MOD / "info.json").read_text(encoding="utf-8"))
    name, version = info["name"], info["version"]

    changelog = (MOD / "changelog.txt").read_text(encoding="utf-8")
    newest = re.search(r"^Version: (\S+)", changelog, re.M)
    if not newest or newest.group(1) != version:
        fail(f"changelog.txt's newest entry is {newest and newest.group(1)}, info.json says {version}")
    if not (MOD / "thumbnail.png").exists():
        if not draft:
            fail("thumbnail.png is missing (144 x 144, shown on the mod portal and in the game's mod list); --draft builds without it")
        print("draft: no thumbnail.png")

    files = {}
    for path in sorted(MOD.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(MOD).as_posix()
        module = rel[:-4] if rel.endswith(".lua") else None
        if module in DEV_MODULES:
            continue
        files[rel] = STUB.encode("utf-8") if module == DEVTOOLS else path.read_bytes()

    # Every require of one of the mod's own modules must point at a shipped
    # file. Other requires, such as "util", are the game's own libraries.
    for rel, data in files.items():
        if not rel.endswith(".lua"):
            continue
        for req in re.findall(r'require\("([^"]+)"\)', data.decode("utf-8")):
            if (MOD / (req + ".lua")).exists() and req + ".lua" not in files:
                fail(f"{rel} requires {req}, which is not in the release")

    # Syntax-check the shipped Lua with Lua 5.2, as Factorio uses.
    try:
        from lupa import lua52
    except ImportError:
        fail("lupa is not installed: python -m pip install -r tests/requirements.txt")
    check = lua52.LuaRuntime().eval("function(s, n) local f, e = load(s, n) return e end")
    for rel, data in files.items():
        if rel.endswith(".lua"):
            err = check(data.decode("utf-8"), rel)
            if err:
                fail(f"syntax error: {err}")

    DIST.mkdir(exist_ok=True)
    out = DIST / f"{name}_{version}.zip"
    folder = f"{name}_{version}"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for rel, data in files.items():
            z.writestr(f"{folder}/{rel}", data)

    left_out = sorted(m + ".lua" for m in DEV_MODULES)
    print(f"{out.relative_to(ROOT).as_posix()}: {len(files)} files, {out.stat().st_size // 1024} KB")
    print("left out: " + ", ".join(left_out))
    print(f"stubbed: {DEVTOOLS}.lua")
    return 0


if __name__ == "__main__":
    sys.exit(main())
