# Factory Stats

A Factorio mod, planned Dec 8, 2026: for every crafting machine, whether it is working, starved or blocked and for how long (OEE-style figures per machine), and, when a machine is starved, where its ingredient is going (every machine that consumes that item, how much each takes, and the logistics network's stock). The spec is [docs/spec.md](docs/spec.md) and it is the source of truth. Milestone 0 (the probe, run twice in the user's own save) is done, Dec 8, 2026; findings in spec section 4a. Milestone 1 (the data layer and unit tests) is done, Dec 8, 2026: the scenes match and the data layer costs 0.111 ms a tick in the user's save (spec section 11). Milestone 2 (the window, the shortcut, and the Machines tab with filters, Show and Info) is written and passes the tests, Dec 8, 2026; it was checked in game by the user. Milestone 3 (the Items tab: consumers, makers, logistics) is done, Dec 9, 2026: the scenes' Items figures match. Milestone 4 (cost at 10,000 machines, release prep) started Dec 9, 2026: the window's jobs were made about 4 times cheaper outside the game (10-bit ring packing, `model.quick`, best-50 buffer); in-game measurements next. Locale: never leave a value empty (`key=`); the game drops it and shows "Unknown key".

## Layout

- `factory-stats/` is the mod as Factorio loads it, and the root of a release zip. `control.lua` registers every event once and passes it to the data layer and to `devtools.lua`, which loads the development tools (`probe.lua`, `scenes.lua`, `stress.lua`, `kit.lua`, `/fstats-data`); a release replaces it with a stub returning `{}`.
- `factory-stats/stats/`, the data layer:
  - `ring.lua` (pure): one machine's hour as a dense array of 48 numbers, twelve 5-minute buckets of 4 fields: bucket number, the five state counts packed 10 bits each (at most 85 a bucket, so a window is a plain sum of packed numbers; then the hour's running totals in 49 to 52, so an hour window is one read; `ring.VERSION` 3, and `collect.lua` converts older rings once), the ticks the samples stand for, and `products_finished` counted.
  - `model.lua` (pure): the machine list (`list`, `pos`, swap-remove, and the same per surface in `by_surface`, which the window's jobs walk), the schedules (`due_samples`: each machine once per 300 ticks under the per-tick cap, in list order from a random start, each round shifted by a random part of one sample's spacing (given back next round) against aliasing, whole-number credit so nothing is lost to rounding; `due_crafts`: each machine once per 3,600 ticks), observations (`sample` takes the state only; `crafts`, once a minute, takes the recipe key too, and a changed recipe starts the figures afresh), `quick` (a machine's figures as plain numbers, for the jobs) and `figures` (the same as a table: shares, availability, performance, normal crafts = `products_finished` ÷ (1 + productivity)) and `consumption`. `STATE_OF` maps status names to the five states.
  - `collect.lua`: the only module that touches the game. The list comes from a scan, one surface per tick, at install, configuration change, or the first tick if `storage.stats` is missing; then build and clone events and `on_object_destroyed`. It reads only the status per sample, and the recipe, `products_finished`, crafting speed, productivity (entity plus the recipe's research bonus, capped at the recipe's maximum) and recipe time per crafts read. Recipe prototype data, research bonuses and `recipe_io` (each recipe's ingredients and expected products, for the Items tab) are cached outside storage; research events clear the research cache. Data in `storage.stats`.
  - `report.lua` (pure): the text dump behind `/fstats-data`.
  - `views.lua` (pure): the Machines tab's list as a job, 300 machines a tick: filters (surface, state now, machine kind, recipe, ingredient), sort (starved first by default; few-sample machines last), the first 50 units and the totals; a job keeps only its best 50 rows as it goes, never every machine. Also the Items tab's lists (`new_items_job`, `step_items`, `finish_items`): consumers and makers of one item or fluid with their rates, largest first.
- `gui.lua`: the window (milestone 2). Opens from the `factory-stats-toggle` shortcut (no keybinding). Surface and window (5 min or 1 h) drop-downs, filters (state now, machine, recipe, ingredient), totals, a table sortable by any column that updates in place every 5 s, Show (remote view) and Info (one machine read live when clicked: each ingredient held, per craft, per minute, short ones marked). A Machines / Items switch: the Items tab (one item or fluid: consumers, makers, logistic networks; `read_logistics`, which finds the chests requesting the item once a minute and reads only them every 5 s) opens from its picker or from an ingredient in Info. Per-player state and the running job in `storage.gui`.
- `settings.lua`: the map setting `factory-stats-samples-per-tick` (default 50).
- `tests/`: `python tests/run_tests.py` (lupa, Lua 5.2) runs `test_model.lua` (ring, schedules, figures, productivity, recipe changes, the report, a memory estimate: about 14 MB in Lua at 10,000 machines), the Machines tab's list, compiles every Lua file, and runs `probe_smoke.py`, which dry-runs the probe, 20 minutes of the data layer's game adapter, and the window (open, Info, Show, sort, filters, refresh, close) against a small fake game.
- `tools/package.py` builds `dist/factory-stats_<version>.zip` (`--draft` without the thumbnail check): `devtools.lua` becomes a stub returning `{}`, and the development modules (`kit`, `scenes`, `probe`, `stress`, `stats/report`) are left out. Add new development-only modules to its `DEV_MODULES`.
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
- **Built test setups in test saves only**: they build, power and stock entities and change the force. Every such command gives the test kit first (`kit.lua`, adapted from Railnet Health's).

| Command | What it does | Output |
| --- | --- | --- |
| `/fstats-probe [seconds]` | Read-only. Census of the force's crafting machines on every surface, the cost of each read, then samples every machine round robin (one sample each per 5 s) for the given time (default 120 s): statuses per machine, the missing ingredient on starved samples, idle furnaces' recipes, fluid box layouts, and `products_finished` against crafts seen on up to 40 machines read every tick. Also adds a test button to machine windows. No keybinding (spec section 4) | `factory-stats-probe.txt` |
| `/fstats-probe stop` / `clear` | Ends a run early and writes the report / removes the test buttons | — |
| `/fstats-data [minutes]` | Read-only, any save. What the data layer holds: figures by machine kind, the most starved machines, the serialized size of `storage.stats` | `factory-stats-data.txt` |
| `/fstats-data measure` | Read-only, any save. Times the data layer's tick and the window's tick separately for 10 s (open the window first to time its refreshes), then runs each window job whole in one tick on the player's surface, 3 times each: Machines list (sorts starved and machine, filter state now), Items lists and logistics read for iron plates and copper cable, a redraw if the window is open; and the size of `storage.stats` | `factory-stats-measure.txt` |
| `/fstats-stress [machines]` / `visit` / `clear` | TEST SAVES ONLY. The stress factory on its own lab surface `fstats-stress`: assembling machine 3s (default 10,000) in 4 x 4 blocks with substations at the lane crossings, a mix of recipes and stocks (down, starved, working then blocked), and a logistics area with roboports (no robots), a storage chest and 1,000 requester chests | — |
| `/fstats-scenes` / `report` / `trace` / `clear` | TEST SAVES ONLY. Eight machines with known answers (starved, blocked, fed 48%, productivity +40%, steel with a +50% research bonus, fluid starved, unpowered, no recipe), fed every 10 s with their output emptied every tick, plus a roboport (no robots), a storage chest with 500 iron plates and a requester chest asking for 200; `report` puts each one's figures, and the Items tab's for four items with the logistics, beside the expected values; `trace` logs every status change of the fed machines for 20 s | `factory-stats-scenes.txt`, `factory-stats-trace.txt` |
| `/fstats-kit` | Gives the test kit again | — |
| Opening a machine, its test button | Logged while the test buttons are on | `factory-stats-probe-gui.txt` |
