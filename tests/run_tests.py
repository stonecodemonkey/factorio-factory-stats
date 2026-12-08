"""Run the Factory Stats data-layer tests outside Factorio.

Uses lupa's Lua 5.2 runtime (the Lua version Factorio uses):
    python -m pip install -r tests/requirements.txt
    python tests/run_tests.py

Also compiles every .lua file in the mod, since the game-side files are not run here, and
dry-runs the milestone 0 probe against a fake game (probe_smoke.py).
"""
import pathlib
import subprocess
import sys

from lupa import lua52

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "factory-stats"
TESTS = ROOT / "tests"


def compile_all(lua) -> int:
    check = lua.eval('function(src, name) local f, err = load(src, name) return err end')
    failed = 0
    files = sorted(MOD.rglob("*.lua"))
    for f in files:
        err = check(f.read_text(encoding="utf-8"), f.relative_to(ROOT).as_posix())
        if err:
            failed += 1
            print(f"FAIL  compile {err}")
    print(f"{len(files)} files compiled, {failed} failing")
    return failed


def main() -> int:
    lua = lua52.LuaRuntime(unpack_returned_tuples=True)
    path = ";".join(str(p / "?.lua").replace("\\", "/") for p in (MOD, TESTS))
    lua.execute(f'package.path = "{path};" .. package.path')
    failed = lua.execute('return require("test_model")')
    failed += compile_all(lua)
    smoke = subprocess.run([sys.executable, str(TESTS / "probe_smoke.py")], capture_output=True, text=True)
    last = (smoke.stdout.strip().splitlines() or [""])[-1]
    print("probe dry run: " + (last if smoke.returncode == 0 else "FAIL\n" + smoke.stdout[-2000:] + smoke.stderr[-2000:]))
    if smoke.returncode != 0:
        failed += 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
