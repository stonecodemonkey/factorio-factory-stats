# Factory Stats

A Factorio mod, planned Dec 8, 2026: for every crafting machine, whether it is working, starved or blocked and for how long (OEE-style figures per machine), and, when a machine is starved, where its ingredient is going (every machine that consumes that item, how much each takes, and the logistics network's stock). The spec is [docs/spec.md](docs/spec.md) and it is the source of truth. No code yet; next is milestone 0, the probe (spec section 11).

## Layout

- `factory-stats/` will be the mod as Factorio loads it, and the root of a release zip. Created at milestone 0.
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

Once the mod exists, link it with a junction (`%APPDATA%\Factorio\mods\factory-stats` to `factory-stats/` here). The user tests in fresh saves; every setup is built by command, every test command gives the test kit first (adapt Railnet Health's `kit.lua`), and results go to `%APPDATA%\Factorio\script-output\`.
