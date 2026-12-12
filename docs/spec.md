# Factory Stats: specification

Draft 2, Dec 8, 2026: machines and items are the units, not recipes (section 6). First described as "Item Consumers" in `_research/mod-ideas.md` (outside this repo), renamed Factory Stats and narrowed to manufacturing the same day.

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
| How much of the last hour did this assembler spend waiting? | Nothing: status is only "right now" | Working, starved, blocked and down shares for every machine |
| What is this starved machine short of? | "Item ingredient shortage" | The ingredient, named, when the player asks (5.4) |
| Which machines consume iron gears, and how much each? | Only the surface total | Every machine that consumes it, with how much of it each one takes |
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

- **A shortcut-bar button** opens and closes the window from anywhere. **No keybinding** for now (decided Dec 8, 2026): Ctrl + Shift + F is the game's information on the hovered object, and Ctrl + Shift + O is the Train overview. Players can still bind the shortcut's control themselves if the mod adds one later.
- **From a machine's window:** a small panel anchored to crafting machine windows (`relative_gui_type.assembling_machine_gui`, `furnace_gui`, `rocket_silo_gui`) with a Factory Stats button that opens the window on that machine. To confirm in milestone 0.
- **No entity.** Nothing to place.

## 4a. Confirmed in game (milestone 0)

The probe ran read-only in the user's own save twice on Dec 8, 2026 (Factorio 2.1.25, ticks 172,648,877 and 172,692,054): 7,095 crafting machines of 14 kinds on 36 surfaces (5 planets, 31 platforms), sampled for 120 s each, 172,800 samples a run. Report: `factory-stats-probe.txt`.

| Question | Answer |
| --- | --- |
| Do anchors attach to machine windows? | Yes. A button anchored to `assembling_machine_gui`, `furnace_gui` and `rocket_silo_gui` appeared and took clicks on a biochamber, an electric furnace, assemblers, a foundry and a rocket silo. `on_gui_opened` reports the machine as `entity` with `gui_type` 1 |
| Is Ctrl + Shift + F free? | **No.** The game uses it for information on the hovered object. The mod ships without a keybinding for now (section 4) |
| Where are a machine's ingredients? | `defines.inventory.crafter_input`, one name for assemblers, furnaces and silos (also `crafter_output`, `crafter_modules`, `crafter_trash`) |
| How are fluids read? | **2.1 has no `LuaFluidBox`**: reading `entity.fluidbox` is an error on every machine, and the class page is gone. Fluid storages are read by index: `fluids_count`, `get_fluid(i)`, `get_fluid_box_prototype(i).production_type` (`input`, `output`). Confirmed by the second run: a light-oil cracking plant holds water 9.5, light oil 120 and petroleum gas 12 (output) in storages 1 to 3; a coal liquefaction refinery holding 36.8 of 50 steam is short of steam. Reading all of a machine's storages costs 0.34 µs, their production types 0.7 µs |
| What does `products_finished` count? | **Crafts, including productivity bonus crafts, not items.** Explosives (2 per craft): 13 crafts, +13. Foundry gears at +50%: 379 crafts and 189 bonus, +570. Steel at +0% on the machine: 7 crafts and 7 bonus, +14 (steel productivity research, which the entity's `productivity_bonus` doesn't include). The second run's watched machines had no research bonus, so reading it from `force.recipes[name].productivity_bonus` is still unconfirmed: milestone 1 tests it in a test save |
| A furnace's recipe | `get_recipe()` returns it while the furnace holds it, even when it's full. When idle and empty it returns nil, and `previous_recipe` names the last one (recyclers: "copper-plate-recycling"). A furnace never used has neither |
| Naming the missing ingredient | Works for items: a kovarex centrifuge holding 11 of 40 U-235 is short of U-235; a nuclear reactor assembler holding 382 of 500 concrete is short of concrete. Of 43,487 starved samples, 40,170 had one ingredient short and 2,855 several. The first run read every fluid as 0 (the `fluidbox` error); with 2.1's reads, the second run had 42,953 starved samples with one ingredient short and 553 with several (2,855 before). Quality recipes come back with their quality (an epic LDS casting, a legendary productivity module 2) |

**Read costs**, average per machine, after taking off pcall's own 0.22 µs: status 0.31 µs, `get_recipe()` 0.38 µs, `products_finished` 0.13 µs, `crafting_speed` 0.13 µs, the input inventory's contents 1.15 µs. Finding all 7,095 machines on every surface took **198 ms** in one tick.

**The sampling** (24 machines a tick for a 5-second period) cost **0.12 ms a tick** on average, over the 0.1 ms target. It included the probe's own extras (examples, map tags, failed fluid reads, which raise errors), but naming the missing ingredient on every starved sample, a quarter of all samples, is the expensive part. The mod doesn't poll it at all (section 5.4), so a sample is a status read plus a recipe read.

**What a real factory looks like.** Shares of samples per machine kind:

| Machine | Blocked (output full) | Working | Starved | Down |
| --- | --- | --- | --- | --- |
| Electric furnace | 93% | 4% | 2% | — |
| Assembling machine 3 | 72% | 17% | 10% | 1% |
| Chemical plant | 68% | 24% | 7% | 2% |
| Foundry | 57% | 40% | 2% | — |
| Crusher | 26% | 18% | 49% | 6% |
| Recycler | 2% | 31% | 68% | — |
| Biochamber | 30% | 28% | 17% | 24% |
| Rocket silo | 98% (waiting to launch) | 2% | — | — |

**An assembler idle with anything in its output reports `full_output`**, even far from a full stack (a trace of the scenes, Dec 8, 2026: 12 gears, input empty); a furnace in the same position reports `no_ingredients`. In a factory an output inserter empties a machine at once, so items left in an output mean nothing is taking them, and blocked is honest there. Most machines in a well-built factory are blocked most of the time, because their output is buffered and the demand is met. That is not a loss, and the window must not present it as one (section 12, question 6). Recyclers on scrap are starved by design.

## 5. The machines

### 5.1 Which machines

Every entity of the three crafting machine types, on every surface, planets and space platforms alike:

| Type | Space Age machines (2.1.25 dump) |
| --- | --- |
| `assembling-machine` | Assembling machines 1 to 3, chemical plant, oil refinery, centrifuge, foundry, electromagnetic plant, cryogenic plant, biochamber, crusher, captive biter spawner |
| `furnace` | Stone, steel and electric furnaces (not the recycler, below) |
| `rocket-silo` | Rocket silo |

Modded crafting machines are included automatically, since they have the same types.

**Recyclers are left out** (decided Dec 12, 2026): a machine whose crafting categories are all recycling ones. A recycler's recipe changes with every item it takes, so its figures keep starting afresh (19 of 40 machines in the user's perf check restarted in 10 minutes), recycling isn't making, and Fulgora and upcycling farms crowd the lists. A save from before this drops them once (`storage.stats.version` 2). A recycling view of its own is in section 12.

**The machine is the unit.** Its recipe (with its quality) is something the machine has, shown beside it and used to filter, never a row of its own. A machine with no recipe is counted, but only as down.

### 5.2 States

Each sample reads the machine's `status` and sorts it into one of four states. The list is a first draft from `defines.entity_status`; milestone 0 records which statuses each machine type actually reports, and any status not listed counts as **Other** and is shown, so nothing is hidden.

| State | Statuses | Meaning |
| --- | --- | --- |
| **Working** | `working`, `normal`, `low_power` | Crafting. Low power slows a machine without stopping it, so it shows up in performance (5.3), not here |
| **Starved** | `item_ingredient_shortage`, `fluid_ingredient_shortage`, `no_ingredients`, `no_input_fluid`, `waiting_for_source_items`, `missing_required_fluid` | Waiting for input |
| **Blocked** | `full_output`, `full_burnt_result_output`, `waiting_for_space_in_destination`, `waiting_to_launch_rocket`, `preparing_rocket_for_launch`, `launching_rocket` (a silo building no parts while its rocket goes) | Waiting for its output to be taken away |
| **Down** | `no_power`, `no_fuel`, `no_recipe`, `recipe_not_researched`, `disabled_by_control_behavior`, `disabled_by_script`, `marked_for_deconstruction`, `frozen`, `not_plugged_in_electric_network`, `recharging_after_power_outage`, `paused`, `disabled` | Not a supply chain problem |

A furnace with nothing in its input reports a starved status, as does an assembler, so an idle furnace line counts as starved. That is intended: a furnace with no ore is starved.

### 5.3 The figures (OEE)

For each machine, over a window the player picks (5 minutes or 1 hour):

| Figure | How | Meaning |
| --- | --- | --- |
| **Availability** | Samples not down ÷ all samples | The share of time the machine could have run |
| **Working, starved, blocked** | Each state's samples ÷ samples not down | How the available time was spent, shown as one bar and three percentages. Starved and blocked are the losses this mod is about |
| **Performance** | Crafts finished ÷ crafts possible | Crafts possible = crafting speed × working time ÷ recipe time. Catches low power and anything else that slows a working machine. Shown with a margin: see below |
| **Consumption** | Crafts finished × each ingredient's amount, per minute | How much of each item and fluid the machine takes, measured. Section 6.2 is built from it |

OEE's third factor, quality (good parts ÷ all parts), doesn't apply: every craft is good. Factorio's quality tiers are a different thing; they appear only as part of the machine's recipe (5.1).

Crafting machines count their finished crafts (`products_finished`), so rates are measured, and include modules and beacons without the mod working them out. The count includes productivity bonus crafts (section 4a), which consume nothing, so a machine's normal crafts are its count ÷ (1 + its productivity), where productivity is the entity's `productivity_bonus` plus the recipe's research bonus (`force.recipes[name].productivity_bonus`); products use the count as it is.

**Performance as shown** (decided Dec 12, 2026, after `/fstats-data perf` in the user's save: busy machines read 104 to 106% over 10 minutes against 99.7 to 100.2% exact). Two causes, two fixes:

- Crafts are read once a minute, and a read's crafts were all put in the bucket of the read, so a window's oldest bucket held up to a minute of earlier crafts: about +5% on 10 minutes, +1% on an hour. Each read's crafts are now shared among the buckets since the last read by their ticks (`ring.add_crafts_over`).
- The working share is sampled, so performance has a relative error of about √((1 − p) ÷ working samples). A figure within 2σ of 100% or above it shows as 100% (a machine can't beat its speed; above 100% reads as the mod counting wrong), a figure clearly below shows as it is, and under 10 working samples it shows –. The tooltip gives the measured figure and its range; sorting uses the figure shown (`model.performance`). Crafts quicker than a tick (recyclers, casting) also read a few percent high, because the status is an end-of-tick snapshot.

**A machine both starved and blocked** over the window points to a ratio problem (too many or too few machines for its neighbours), not a shortage. The Machines tab marks it.

### 5.4 Naming the missing ingredient

Starved is enough for the figures; which ingredient is missing is **never polled** (decided Dec 8, 2026). The player finds out by going to the machine (Show), or by clicking the machine's **Info** button, which reads it at that moment: the mod compares the recipe's ingredients with the machine's input inventory (`crafter_input`) and its input fluid storages, and any ingredient with less than one craft's worth is short. It costs about 8 µs, once, per click.

## 6. The window

One window, in the game's style, with a surface picker (default: the player's surface), a window picker (5 min, 1 h) and two tabs: **Machines** answers the OEE question, **Items** answers "where is it being consumed?". Each player has their own tab, sort order, filters, surface and window. Refreshed every 5 seconds while open, writing only the cells that change, as Railnet Health does.

### 6.1 Machines (the default tab)

One row per machine on the surface. A factory has thousands, so the tab shows the first 50 rows of the current sort and counts the rest, as Railnet Health's Problems tab does; the filters narrow it to the machines that matter.

| Column | Shows |
| --- | --- |
| Machine | Its icon, with a Show button (remote view at the machine) and an Info button (its detail, 5.4) |
| Recipe | Icon and quality |
| Now | Its state at the last sample, and for how long (from consecutive samples) |
| Availability | % |
| Working / Starved / Blocked | One three-colour bar, with the percentages and the sample count in its tooltip. Starved is the alarm colour; blocked is a neutral colour, because a full output usually means demand is met |
| Performance | % |

- **Sort** by any column. The default puts the most time starved first. Blocked is not sorted as a loss by default (decided Dec 8, 2026: in a healthy factory most machines are blocked most of the time, section 4a); sorting by the Blocked column is still one click.
- **Filters:** state now (starved, blocked, down), machine type, and a recipe or ingredient picker ("only machines making green circuits", "only machines that use copper cable").
- **Totals** above the table, for the machines the filters leave: their average availability, state bar and performance. This is the only place machines are added together, and it follows whatever the player filtered, so a recipe total is just the recipe filter.
- **Info** on a row opens the machine's detail below, read at that moment: each ingredient with how much the machine holds, what one craft needs and its consumption per minute, with the short ones marked (5.4). Each ingredient links to the Items tab for it.

### 6.2 Items

Pick one item or fluid, with its quality, or arrive from an ingredient in a machine's Info.

- **Consumers:** one row per machine that consumes it: the machine and Show button, its recipe, **how much of this item it took per minute** over the window, its share of the surface's total, and its state bar. Sorted by consumption, largest first, so the top rows are where the item goes. The surface total heads the list.
- **Makers:** one row per machine that makes it, the same columns with production instead of consumption. The other half of "why is it short?": the makers may be starved themselves.
- **Logistics** (items only): for each logistic network on the surface that holds or requests the item: the stock in storage, the amount in flight, and the total requested by requester and buffer chests, with the number of chests. Arriving from a starved machine, the network that machine is in comes first.

Matching requester chests to the machines they feed (by following inserters) is later (section 12).

As built (milestone 3, Dec 9, 2026):

- A **Machines / Items** switch in the toolbar. The Items tab has an item picker with quality (`item-with-quality`) and a fluid picker; the signal picker was dropped because it can't choose a quality (found in game, Dec 9, 2026). The Machines tab gained a quality filter (`quality` picker; empty means any quality). Also, clicking an ingredient's name in a machine's Info opens the Items tab for it, with that machine's logistic network first.
- The consumers and makers are worked out as a job, 300 machines a tick, like the Machines tab, and refreshed every 5 s; each side shows its first 50 rows.
- **Used** is the ingredient's amount × normal crafts. **Made** is the product's expected amount (amount, or the mean of `amount_min` and `amount_max`, × `independent_probability` × its slice of `shared_probability`, + `extra_count_fraction`) × every finished craft, less the part `ignored_by_productivity` on the bonus crafts (kovarex: 41 a craft, 40 ignored, so +10% gives 41.1).
- An item ingredient or product has the recipe's quality; a fluid has none. Products that quality modules make at a higher quality, and 2.1's `quality_change` on a product (no vanilla recipe uses it, 2.1.25 dump), are not followed.
- **Logistics:** each of the player's force's networks on the surface that holds, requests or brings the item: available (`get_item_count`, the whole network: storage, providers and buffers), on the way (`targeted_items_deliver` of requester and buffer chests), requested (their filters' counts for the item, any quality or the same) and the number of chests asking. Only `logistic-container` entities count, so characters, vehicles and silos are left out. Ordered: the machine's network (arriving from Info), then the most requested. Read once per refresh while the tab is open; its cost is measured in milestone 4.

## 7. Cost

There are no events for status changes, so the data layer polls. It is built to cost little whether or not anyone looks:

| Work | When | How |
| --- | --- | --- |
| **The machine list** | Built at install or configuration change, one surface per tick (a single scan of 7,095 machines on 36 surfaces took 198 ms); then kept by build, remove, clone and surface events | Never scanned again |
| **Status samples** | Every tick, a few machines | Round robin over the list. The number per tick is the machine count ÷ the sampling period (default 5 s, 300 ticks), capped by a map setting (default 50 a tick, to be set from the milestone 0 cost). Above the cap, each machine is sampled less often, and the window says so |
| **Recipe** | With the crafts read, once a minute | `get_recipe()`, or a furnace's `previous_recipe` when idle; a change of recipe starts the machine's figures afresh, so it is noticed up to a minute late. Reading it with every sample made a sample cost several microseconds (measured Dec 8, 2026) |
| **Missing ingredient** | Never polled: read once when the player clicks Info | Section 5.4 |
| **Crafts finished** | Once a minute per machine, spread over the ticks | `products_finished` and the current crafting speed; the difference since the last read is the crafts. A change of recipe discards that difference |
| **Logistics** | Only while the Items tab is open, every 5 s | Read for one item |

**The sample cap, measured (Dec 9, 2026).** In the user's save (7,095 machines, one sample each every 5 s, about 24 a tick) the data layer cost 0.106 to 0.151 ms a tick from run to run: status samples 0.055 to 0.093 ms, the crafts reads (2 a tick) 0.035 to 0.040 ms, scheduling 0.012 ms. Each game read on its own costs 0.2 to 0.4 µs in a tight loop over 2,000 machines, but a sample costs 2.3 to 3.9 µs in the real tick and a crafts read about 17 to 20 µs: in the tick every machine's data is cold in the CPU cache, and the garbage collector's work is paid by whatever allocates (the crafts read makes a recipe object, a quality object and, until then, a key string). So the cost follows the number of machines touched a tick, and only the cap bounds it. **Decided Dec 9, 2026 (the user's choice): the cap's default is 20 samples a tick.** Up to 6,000 machines each is sampled every 5 s; above that each is sampled less often (7,095 every 5.9 s, 10,000 every 8.3 s), and the Machines tab says so under its totals. An hour then still has 430 to 720 samples a machine (within about ±4 to 5%). Players can raise the cap in the map settings.

**The crafts read and the window's target (decided Dec 9, 2026, the user's choices).** The crafts read stays once a minute for every machine, outside the cap: about 14 µs a read, 0.030 ms a tick in the user's save (data layer 0.097 ms) and 0.038 ms at 10,000 machines (data layer 0.13 ms in the stress factory, accepted). The window's target was 5 ms per refresh; a Machines refresh at 10,000 machines on one surface costs about 13 ms, but as a job of 300 machines a tick (about 0.4 ms each), so the target is now per tick, what a player can feel. After a job, the logistics read and the redraw each get a tick of their own.

**Sampling and aliasing.** A machine sampled at a fixed period could fall in step with a clocked build (a circuit that runs it on a 5-second cycle) and report a share that is far off. Each round therefore visits the machines in a new order, shuffled with the game's deterministic random generator, so samples land at different points in any cycle.

**How many samples are enough.** At one sample every 5 seconds, an hour gives 720 samples per machine; a share is then within about ±4% (95%). Totals over many machines (6.1's filtered totals, 6.2's surface total) have as many samples as their machines together. Figures with fewer than 30 samples are shown greyed, with the count in the tooltip.

**Memory.** Both tabs need history per machine, so that is where it lives. Per machine: its last state and since when, its recipe, the last `products_finished`, and a ring of twelve 5-minute buckets (the hour). Each bucket holds the four state counts packed into one number (at most 60 samples each, so 6 bits each), the crafts finished and the crafts possible. Consumption per item is worked out from a machine's crafts and its recipe when the Items tab is open, so nothing is stored per item. At 10,000 machines that is about 400,000 numbers; milestone 1 measures the real size, as Railnet Health's tests do. If it is too large, the hour falls back to a running (exponentially weighted) share per machine.

**Targets** (to be confirmed in milestone 0, measured in milestone 4):

| Work | Target at the stress test (10,000 machines) |
| --- | --- |
| Status samples and crafts read, every tick | Under 0.1 ms a tick on average, no tick over 0.5 ms (bounded by the cap of 20 samples a tick, decided Dec 9, 2026) |
| Window, only while open | No tick over 1 ms, and under 0.05 ms a tick on average (0.1 ms on a surface of 10,000 machines, accepted Dec 9, 2026); under 10 ms when a click rebuilds a tab. Exception: finding the chests that request the Items tab's item, about 3 to 5 ms once a minute |

## 8. Multiplayer

- Data is per force and shared: every player of a force sees the same numbers.
- Each player has their own window, tab, sort order, surface and window length.
- Show uses remote view at the machine, as Railnet Health's Show does for a station.

## 9. Reused from Railnet Health and Ratio Combinator

Adapted under the same MIT licence:

- **Railnet Health:** the window, the shortcut, refresh-in-place, folding sections, Show buttons and sortable tables (`gui.lua`, `gui_tabs.lua`); the ring of 5-minute buckets (`dashboard/ring.lua`); spreading work over ticks; the test kit (`kit.lua`); `tools/package.py`; the test runner.
- **Ratio Combinator:** production statistics reads (`made`/`used`), and the logistic network reads behind `logistics.contents`.

## 10. Testing

- **Unit tests** outside the game with lupa (Lua 5.2), against a mock of the game: state sorting, bucket rollover, shares and their sample counts, performance, consumption per item, recipe changes, the missing ingredient read for Info, removed machines, and a memory estimate.
- **In-game probes** for every API fact the design depends on, starting with milestone 0. The milestone 0 probe is read-only and runs in the user's own save, so its statuses, costs and missing ingredients come from a real factory (decided Dec 8, 2026).
- **Scenes** built by command for known answers: an assembler line with a starved stage, a blocked stage and a balanced one; a furnace column running out of ore; a chemical plant short of a fluid; a requester chest and a starved assembler on one logistic network.
- **A stress factory** built by command on a lab surface, with 10,000 machines in a mix of states, for section 7's targets.
- Tests run in fresh saves; every setup is built by command, and every test command gives the test kit.

## 11. Milestones

| # | Work | Done when |
| --- | --- | --- |
| 0 | Probe, read-only in the user's own save: statuses per machine kind; `products_finished` with productivity; a furnace's recipe when idle; input inventories and fluid storages; read costs; the relative GUI anchors; the keybinding | **Done, Dec 8, 2026:** two runs, section 4a. Carried to milestone 1: reading the recipe research productivity bonus |
| 1 | Data layer and unit tests | Tests pass; the scenes' figures match their known answers. **Done, Dec 8, 2026:** 45 tests pass. The eight scenes match after 10 minutes (120 samples each): the fed machines' working shares within sampling error (51% for 48%, 61% for 60%, 73% for 80%), crafts per minute exact (72.0, 36.0, 6.0), and the research productivity bonus read correctly. In the user's save the data layer holds 7,095 machines in about 3 MB serialized and costs **0.111 ms a tick** (target 0.1, for milestone 4). Found on the way: a shuffled visiting order cost cache misses (list order now); reading the recipe every sample was the main cost (once a minute now); a power-of-two LCG's low bits locked samples to a 10 s cycle (Park-Miller now); an idle assembler with items in its output reports `full_output` |
| 2 | Window and shortcut; the Machines tab with filters, Show and Info | The scenes' starved and blocked machines are found; Info names what a starved one is short of |
| 3 | The Items tab: consumers, makers and logistics | Values match the scenes. **Written, Dec 9, 2026:** 71 tests pass; the window's dry run covers the tab, the picker, the Info link and the logistics read. The scenes gained a roboport, a storage chest with 500 iron plates and a requester chest asking for 200, and `/fstats-scenes report` now lists the Items tab's figures for iron plates, gears, steel and petroleum gas beside the expected ones. **Done, Dec 9, 2026:** after 14 minutes every value matches: iron plates used 246.0/min by 6 (144, 72, 30 and three at 0), gears made 122.4/min by 5 (productivity's 50.4 included), steel made 9.0/min (research +50%), petroleum gas 1 consumer at 0; the starved machine's network first with 500 available, 0 on the way, 200 requested by 1 chest. Found on the way: an empty locale value (`info-short=`) is dropped by the game and shows "Unknown key". Confirmed by the user in game, Dec 9, 2026: quality picking works on both tabs, the "Unknown key" is gone, and no filter picker closes the window |
| 4 | Cost measured at 10,000 machines; release 1.0 | Targets in section 7 met; then the user uses it in their own builds before any release. **In progress, Dec 9, 2026**, measured in the user's save on a surface of 2,653 machines: a Machines refresh went from 8 ms to about 4 ms and its redraw from 2 ms to 0.6 to 0.9 ms (each window job walks only its surface, rings keep the hour's running totals, a job keeps only its best 50 rows, a redraw writes only changed cells); Items lists 3 to 2 ms; the logistics read from 5 ms every refresh to 0.5 ms (the requesting chests are found once a minute, 5 ms then); the window open costs 0.024 ms a tick on average. The data layer's cap is now 20 samples a tick (section 7). The stress factory (10,000 machines on one surface, Dec 9, 2026): data layer 0.099 to 0.131 ms a tick; one job step 0.45 to 0.63 ms, a redraw 0.51 to 0.69 ms, the cached logistics read for 500 requesting chests 1.0 to 1.1 ms (at the line); a whole Machines refresh about 13 ms, Items 6 to 11 ms; with the window open 0.078 ms a tick on average, accepted by the user (the average target is 0.1 ms on huge surfaces; 0.024 ms in the user's save). Release prepared (Dec 9, 2026: `tools/package.py`, changelog, README, version 1.0.0), not published: the user uses it in their own builds first. Missing: thumbnail.png |

## 12. Open questions and later

1. A 10-hour window: worth its memory?
2. Requester chests matched to the machines they feed, by following inserters, so the Item tab can say which chests take an item (deferred, Dec 8, 2026).
3. Links from Railnet Health stations or Platform Health deliveries to the machines that consume what they carry.
4. Whether a "Show on map" overlay (tinting starved machines) is worth it, or whether alt-mode's icons are enough.
5. Belts are out of scope (decided Dec 8, 2026).
6. ~~How to show blocked.~~ **Settled, Dec 8, 2026:** sort by starved by default and show blocked in a neutral colour (section 6.1). Telling *demand met* from *blocked while something downstream starves* stays a possible later refinement.
7. ~~The keybinding.~~ **Settled, Dec 8, 2026:** none for now (section 4).
8. A recycling view (Dec 12, 2026): recyclers are left out of 1.0.0 (5.1). A tab or mod of its own could measure them by items taken and given per minute, not by recipe.
9. ~~Fuel consumers.~~ reactors, heating towers, boilers, fusion reactors and burner machines consume fuel, which the Items tab doesn't count, so an item like a nuclear fuel cell shows makers and no consumers. Not crafting machines and not counted by crafts; their use would come from fuel burned (energy ÷ fuel value). **Dropped** (the user, Dec 12, 2026): fuel stays out of scope (section 3); the portal says so.
