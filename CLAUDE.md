# Factory Stats

A Factorio mod, planned Dec 8, 2026: for every crafting machine, whether it is working, starved or blocked and for how long (OEE-style figures per machine), and, when a machine is starved, where its ingredient is going (every machine that consumes that item, how much each takes, and the logistics network's stock). The spec is [docs/spec.md](docs/spec.md) and it is the source of truth. Milestone 0 (the probe, run twice in the user's own save) is done, Dec 8, 2026; findings in spec section 4a. Next is milestone 1: the data layer and unit tests.

## Layout

- `factory-stats/` is the mod as Factorio loads it, and the root of a release zip. `control.lua` passes events to `devtools.lua`, which loads the development tools (now only `probe.lua`); a release replaces it with a stub returning `{}`.
- `tests/` will run the data layer outside the game with lupa (Lua 5.2), against a mock of the game.
- `tools/` will hold `package.py`, adapted from Railnet Health.
- `docs/` holds the spec.

## Target and rules

- Factorio 2.1 with Space Age, like Ratio Combinator and Railnet Health.
- Manufacturing only: crafting machines and the items and fluids their recipes use. No labs, fuel, turrets, construction or belts (spec section 3).
- Read-only: it never changes machines, recipes or requests.
- Light polling: status sampling is the one always-on cost and runs under a per-tick budget (spec section 7). Everything else runs only while a window is open.
- Player features live in the GUI, never in chat commands. Commands are for development only.
- No dependency on Ratio Combinator or Railnet Health; adapt their code instead (spec section 9).
- Keep documents as local Markdown in `docs/`.
- Local only: no GitHub repo and no push until the user asks (decided Dec 8, 2026).
- The units are machines and items, never recipes: a recipe is a column and a filter (spec section 6, decided Dec 8, 2026).
- Check API facts at https://lua-api.factorio.com/latest/ and confirm anything undocumented with an in-game probe built by command.
- `require` only at the top of a file: Factorio refuses it inside an event or command.

## In-game tests

`%APPDATA%\Factorio\mods\factory-stats` is a junction to `factory-stats/` here (made Dec 8, 2026), so edits are live (control-side Lua needs a save and reload; `info.json`, `data.lua` and `locale/` need a restart). Results go to `%APPDATA%\Factorio\script-output\`, which Claude reads directly.

Two kinds of test:

- **Read-only probes in the user's own save.** The user asked for the milestone 0 probe to watch their real factory (Dec 8, 2026). Such a probe never builds, gives or changes anything: no kit, no force changes. Its run state stays out of `storage` (profilers can't be saved), so a reload mid-run ends it without a report.
- **Built test setups in fresh saves**, later: every setup is built by command, every such command gives the test kit first (adapt Railnet Health's `kit.lua`).

| Command | What it does | Output |
| --- | --- | --- |
| `/fstats-probe [seconds]` | Read-only. Census of the force's crafting machines on every surface, the cost of each read, then samples every machine round robin (one sample each per 5 s) for the given time (default 120 s): statuses per machine, the missing ingredient on starved samples, idle furnaces' recipes, fluid box layouts, and `products_finished` against crafts seen on up to 40 machines read every tick. Also adds a test button to machine windows. No keybinding (spec section 4) | `factory-stats-probe.txt` |
| `/fstats-probe stop` / `clear` | Ends a run early and writes the report / removes the test buttons | — |
| Opening a machine, its test button | Logged while the test buttons are on | `factory-stats-probe-gui.txt` |
