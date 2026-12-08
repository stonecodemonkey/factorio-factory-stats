# Factory Stats: specification

Draft 1, Dec 8, 2026. First described as "Item Consumers" in `_research/mod-ideas.md` (outside this repo), renamed Factory Stats and narrowed to manufacturing the same day.

A Factorio 2.1 mod that answers two questions the game can't: **is each machine working, starved or blocked, and for how long?** and **when a machine is starved, where is its ingredient going?** It treats the factory as an industrial engineer would: every crafting machine is a workstation, its idle time is either a supply problem (starved) or a downstream problem (blocked), and the figures are OEE-style. Every row has a button that takes the player to the machine.

## 1. What the game already shows

| Where | Shows |
| --- | --- |
| Production statistics | How much of each item and fluid a surface produced and consumed, over windows from 5 seconds to all time |
| A machine's window and tooltip | Its status right now ("Working", "Item ingredient shortage", "Output full", "No power"), its recipe and its inventory |
| Alt-mode | A status icon on idle machines, and each machine's recipe |
| Factoriopedia | Which recipes an item is used in |
| Logistic network window | What the network holds in storage, and its robots |

It answers "how much does my factory make?" and "what is this one machine doing right now?" very well. Factory Stats repeats none of it.

## 2. What it can't show

| Question | The game | Factory Stats |
| --- | --- | --- |
| How much of the last hour did my green circuit assemblers spend waiting? | Nothing: status is only "right now" | Working, starved, blocked and down shares, per recipe and per machine |
| What is this starved machine short of? | "Item ingredient shortage" | The ingredient, named |
| Which machines consume iron gears, and how much each? | Only the surface total | Every machine whose recipe uses it, with its measured rate |
| Where is the logistics network's stock of an item going? | Only the stock in storage | Stock, in flight and requested, beside the machines that consume it |
| Are my machines running at their rated speed? | Nothing | Crafts finished against crafts possible |

## 3. Principles

1. **Manufacturing only.** Crafting machines and the items and fluids their recipes consume and make. Labs, fuel, turrets, ammunition, construction and belts are out of scope (decided Dec 8, 2026).
2. **Read-only.** It never changes machines, recipes, requests or anything else in the world. It shows, and it takes the player to look (remote view). This mirrors Ratio Combinator's principle 8 and Railnet Health's principle 2.
3. **Players never need the chat.** Everything is in the GUI. Commands are for development only.
4. **Deterministic and saved.** All data lives in `storage`, so every multiplayer client computes the same values and they survive saving and loading.
5. **Light polling.** History needs sampling while no window is open; that is the mod's one always-on cost, and it runs under a fixed budget per tick (section 7). Everything else runs only while a window is open.
6. **Honest figures.** Shares come from samples, so the window says how many samples stand behind a figure, and shows none rather than a guess when there are too few.
7. **No dependency** on Ratio Combinator or Railnet Health. Code and findings are adapted from them (section 9).

## 4. Opening it

- **A shortcut-bar button** and **a keybinding**, Ctrl + Shift + F (check for clashes with the game's and Railnet Health's in milestone 0), open and close the window from anywhere.
- **From a machine's window:** a small panel anchored to crafting machine windows (`relative_gui_type.assembling_machine_gui`, `furnace_gui`, `rocket_silo_gui`) with a Factory Stats button that opens the window on that machine. To confirm in milestone 0.
- **No entity.** Nothing to place.

## 5. The machines

### 5.1 Which machines

Every entity of the three crafting machine types, on every surface, planets and space platforms alike:

| Type | Space Age machines (2.1.25 dump) |
| --- | --- |
| `assembling-machine` | Assembling machines 1 to 3, chemical plant, oil refinery, centrifuge, foundry, electromagnetic plant, cryogenic plant, biochamber, crusher, captive biter spawner |
| `furnace` | Stone, steel and electric furnaces, recycler |
| `rocket-silo` | Rocket silo |

Modded crafting machines are included automatically, since they have the same types.

A machine is grouped by its **recipe and the recipe's quality**: legendary plastic and normal plastic are separate rows. A machine with no recipe is counted, but only as down.

### 5.2 States

Each sample reads the machine's `status` and sorts it into one of four states. The list is a first draft from `defines.entity_status`; milestone 0 records which statuses each machine type actually reports, and any status not listed counts as **Other** and is shown, so nothing is hidden.

| State | Statuses | Meaning |
| --- | --- | --- |
| **Working** | `working`, `normal`, `low_power` | Crafting. Low power slows a machine without stopping it, so it shows up in performance (5.3), not here |
| **Starved** | `item_ingredient_shortage`, `fluid_ingredient_shortage`, `no_ingredients`, `no_input_fluid`, `waiting_for_source_items`, `missing_required_fluid` | Waiting for input |
| **Blocked** | `full_output`, `full_burnt_result_output`, `waiting_for_space_in_destination`, `waiting_to_launch_rocket` | Waiting for its output to be taken away |
| **Down** | `no_power`, `no_fuel`, `no_recipe`, `recipe_not_researched`, `disabled_by_control_behavior`, `disabled_by_script`, `marked_for_deconstruction`, `frozen` | Not a supply chain problem |

A furnace with nothing in its input reports a starved status, as does an assembler, so an idle furnace line counts as starved. That is intended: a furnace with no ore is starved.

### 5.3 The figures (OEE)

For each recipe, and each machine, over a window the player picks (5 minutes, 1 hour; later 10 hours):

| Figure | How | Meaning |
| --- | --- | --- |
| **Availability** | Samples not down ÷ all samples | The share of time the machine could have run |
| **Working, starved, blocked** | Each state's samples ÷ samples not down | How the available time was spent, shown as one bar and three percentages. Starved and blocked are the losses this mod is about |
| **Performance** | Crafts finished ÷ crafts possible | Crafts possible = crafting speed × working time ÷ recipe time. Catches low power and anything else that slows a working machine |
| **Rate** | Crafts finished × each ingredient's amount, per minute | What the machine or recipe consumes, measured |
| **Short of** | The ingredient most often missing when starved | Named, with its share of starved samples |

OEE's third factor, quality (good parts ÷ all parts), doesn't apply: every craft is good. Factorio's quality tiers are a different thing; they appear only as part of the recipe (5.1).

Crafting machines count their finished crafts (`products_finished`), so rates are measured, and include modules, beacons and productivity without the mod working them out. Milestone 0 confirms whether a productivity bonus craft adds to the count; if it does, ingredient rates are worked out from normal crafts only.

**A recipe both starved and blocked** points to a ratio problem (too many or too few machines for their neighbours), not a shortage. The overview marks it.

### 5.4 Naming the missing ingredient

The game says a machine is starved, not of what. On a starved sample, the mod compares the recipe's ingredients with the machine's input inventory and fluid boxes; any ingredient with less than one craft's worth is the one it is short of. If several are short, each is counted. This read happens only on starved samples, which keeps its cost in proportion to the problem.

## 6. The window

One window, in the game's style, with a surface picker (default: the player's surface), a window picker (5 min, 1 h) and three tabs. Each player has their own tab, sort order, surface and window. Refreshed every 5 seconds while open, writing only the cells that change, as Railnet Health does.

### 6.1 Overview (the default tab)

One row per recipe and quality on the surface, sortable by any column:

| Column | Shows |
| --- | --- |
| Recipe | Icon and name, with the quality |
| Machines | How many machines are set to it |
| Availability | % |
| Working / Starved / Blocked | One three-colour bar, with the percentages in its tooltip |
| Performance | % |
| Short of | The most common missing ingredient, with an icon |
| Output | Crafts per minute, and the main product per minute |

Clicking a row opens the recipe's detail below: its machines (section 6.2's columns), and each ingredient with its consumption rate and how often it was the missing one.

### 6.2 Problems

The machines that are starved or blocked right now, longest first, in two sections that fold:

- **Starved:** machine, recipe, short of, starved for how long (from consecutive samples), and its share of time starved over the window.
- **Blocked:** machine, recipe, blocked for how long, share of time blocked.

Each row has a **Show** button (remote view at the machine) and an **Ingredient** button that opens tab 6.3 on the item it is short of. With many problems, the lists keep the rows shown (50 per section) and count the rest.

### 6.3 Item

Pick an item or fluid (with quality), or arrive from the Problems tab.

- **Consumers:** every recipe on the surface that uses it, with machines, measured rate and share of the total. Expand a recipe to see its machines, each with its state, rate and Show button.
- **Logistics** (items only): for each logistic network on the surface that holds or requests it: the stock in storage, the amount in flight, and the total requested by requester and buffer chests, with the number of chests. When arriving from a starved machine, the network that machine is in comes first.
- **Makers:** the recipes on the surface that produce it, with their state bar and rate. This is the other half of "why is it short?": the makers may be starved themselves.

Matching requester chests to the machines they feed (by following inserters) is later (section 12).

## 7. Cost

There are no events for status changes, so the data layer polls. It is built to cost little whether or not anyone looks:

| Work | When | How |
| --- | --- | --- |
| **The machine list** | Built once per surface (`find_entities_filtered` by the three types) at install or configuration change; then kept by build, remove, clone and surface events | Never scanned again |
| **Status samples** | Every tick, a few machines | Round robin over the list. The number per tick is the machine count ÷ the sampling period (default 5 s, 300 ticks), capped by a map setting (default 50 a tick, to be set from the milestone 0 cost). Above the cap, each machine is sampled less often, and the window says so |
| **Recipe** | With each status sample | `get_recipe()`, or a furnace's `previous_recipe` when idle; a change of recipe starts the machine's figures afresh |
| **Missing ingredient** | Only on starved samples | Section 5.4 |
| **Crafts finished** | Once a minute per machine, spread over the ticks | `products_finished` and the current crafting speed; the difference since the last read is the crafts. A change of recipe discards that difference |
| **Logistics** | Only while tab 6.3 is open, every 5 s | Read for one item |

**Sampling and aliasing.** A machine sampled at a fixed period could fall in step with a clocked build (a circuit that runs it on a 5-second cycle) and report a share that is far off. Each round therefore visits the machines in a new order, shuffled with the game's deterministic random generator, so samples land at different points in any cycle.

**How many samples are enough.** At one sample every 5 seconds, an hour gives 720 samples per machine; a share is then within about ±4% (95%). A recipe with 20 machines has 20 times as many. Figures with fewer than 30 samples are shown greyed, with the count in the tooltip.

**Memory.** Per machine: its last state and since when, its recipe, the last `products_finished`, and its counts in the current 5-minute bucket. Per recipe and quality per surface: a ring of twelve 5-minute buckets (the hour), each holding the four state counts, the crafts finished, the crafts possible and the missing-ingredient counts. Per-machine history beyond the current bucket is kept only for the 5-minute window plus a running share for the hour (an exponentially weighted share), so memory grows with machines, not with time. Milestone 1 estimates the size, as Railnet Health's tests do.

**Targets** (to be confirmed in milestone 0, measured in milestone 4):

| Work | Target at the stress test (10,000 machines) |
| --- | --- |
| Status samples and crafts read, every tick | Under 0.1 ms a tick on average, no tick over 0.5 ms |
| Window refresh, only while open | Under 5 ms every 5 s; under 10 ms when a click rebuilds a tab |

## 8. Multiplayer

- Data is per force and shared: every player of a force sees the same numbers.
- Each player has their own window, tab, sort order, surface and window length.
- Show uses remote view at the machine, as Railnet Health's Show does for a station.

## 9. Reused from Railnet Health and Ratio Combinator

Adapted under the same MIT licence:

- **Railnet Health:** the window, the shortcut and keybinding, refresh-in-place, folding sections, Show buttons and sortable tables (`gui.lua`, `gui_tabs.lua`); the ring of 5-minute buckets (`dashboard/ring.lua`); spreading work over ticks; the test kit (`kit.lua`); `tools/package.py`; the test runner.
- **Ratio Combinator:** production statistics reads (`made`/`used`), and the logistic network reads behind `logistics.contents`.

## 10. Testing

- **Unit tests** outside the game with lupa (Lua 5.2), against a mock of the game: state sorting, bucket rollover, shares and their sample counts, performance, rates, recipe changes, the missing ingredient, removed machines, and a memory estimate.
- **In-game probes** for every API fact the design depends on, starting with milestone 0.
- **Scenes** built by command for known answers: an assembler line with a starved stage, a blocked stage and a balanced one; a furnace column running out of ore; a chemical plant short of a fluid; a requester chest and a starved assembler on one logistic network.
- **A stress factory** built by command on a lab surface, with 10,000 machines in a mix of states, for section 7's targets.
- Tests run in fresh saves; every setup is built by command, and every test command gives the test kit.

## 11. Milestones

| # | Work | Done when |
| --- | --- | --- |
| 0 | Probe: the statuses each machine type reports in each situation; `products_finished` on assemblers, furnaces, recyclers and silos, and with productivity; a furnace's recipe when idle; reading input inventories and fluid boxes; the cost of a status read, a recipe read and a `products_finished` read; the relative GUI anchors; the keybinding | Sections 5.2, 5.3, 5.4, 4 and 7's cap are settled from measurements |
| 1 | Data layer and unit tests | Tests pass; the scenes' figures match their known answers |
| 2 | Window, shortcut, keybinding; Overview and Problems tabs with Show | The scenes' problems are found and named |
| 3 | Item tab with consumers, makers and logistics | Values match the scenes |
| 4 | Cost measured at 10,000 machines; release 1.0 | Targets in section 7 met; then the user uses it in their own builds before any release |

## 12. Open questions and later

1. A 10-hour window: worth its memory?
2. Requester chests matched to the machines they feed, by following inserters, so the Item tab can say which chests take an item (deferred, Dec 8, 2026).
3. Links from Railnet Health stations or Platform Health deliveries to the machines that consume what they carry.
4. Whether a "Show on map" overlay (tinting starved machines) is worth it, or whether alt-mode's icons are enough.
5. Belts are out of scope (decided Dec 8, 2026).
