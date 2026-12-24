**Is each machine working, starved or blocked, and for how long? And when it's starved, where is its ingredient going?**

Factory Stats watches every crafting machine on every surface and tells you how it spent the last 5 minutes or the last hour. When a machine is short of an ingredient, it shows you every other machine that consumes that ingredient, how much each one takes, and what your logistic networks hold and request.

Open it from the **Factory Stats** button on the shortcut bar.

![The Factory Stats button on the shortcut bar](https://raw.githubusercontent.com/stonecodemonkey/factorio-factory-stats/v1.0.0/docs/images/shortcut.png)

# Machines tab

Every assembler, furnace, chemical plant, foundry, electromagnetic plant, biochamber and other crafting machine (recyclers aren't counted; see below) on the chosen surface, planets and space platforms alike:

* **State now**, and for how long it has been in it.
* **Working, starved and blocked** as a bar: the share of its time spent crafting, waiting for an ingredient, and waiting for its output to be taken.
* **Availability:** the time it wasn't down (no power or fuel, no recipe, disabled, frozen).
* **Performance:** crafts made against its rated speed while it was working.
* **Crafts a minute**, productivity included.

Sort by any column (the most starved machines come first until you choose another). Filter by state now, machine, recipe, ingredient and quality, and read the totals for whatever the filters leave. The magnifier (**Show**) takes you to the machine in remote view.

The list button (**Info**) reads a machine at that moment: each ingredient it holds, what one craft needs and how fast it uses it, with the ones it's short of marked. Click an ingredient to see where it goes.

Below, the 692 machines working on Vulcanus right now, most starved over the last hour first. The electronic circuit assembler in the third row comes up again in the Items tab.

![The Machines tab on Vulcanus filtered to machines working now and sorted by starved: each row with its state now, availability, a working, starved and blocked bar, performance and crafts a minute](https://raw.githubusercontent.com/stonecodemonkey/factorio-factory-stats/v1.0.0/docs/images/machines.png)

# Items tab

Pick an item (at any quality) or a fluid:

* **Consumers:** every machine that used it, how much a minute and its share of the surface's total, largest first.
* **Makers:** every machine that made it, the same way.
* **Logistic networks:** what each one holds, what robots are bringing, and what requester and buffer chests ask for and how many chests ask. The starved machine's own network comes first.

Below, Info on a processing unit assembler shows it is short of electronic circuits: it holds 13 and a craft needs 20. The Items tab for circuits shows why. Four assemblers used 118 a minute over the last hour, and all of it came from one assembler that was starved most of the time itself, so the shortage is further up the line, in what the circuit maker needs. One logistic network has 4 chests asking for 10,050 circuits and none available.

![The Items tab for electronic circuits, with Info open on a processing unit assembler short of circuits: four starved assemblers using 118 a minute, one starved assembler making them, and a logistic network requesting 10,050 with none available](https://raw.githubusercontent.com/stonecodemonkey/factorio-factory-stats/v1.0.0/docs/images/items.png)

# How it counts

* Each machine's status is sampled every 5 seconds, and the shares come from those samples. Figures with fewer than 30 samples are shown grey until they settle.
* **Blocked** is shown in a neutral colour, not as a fault: in a well-built factory most machines are blocked most of the time, because demand is met. **Starved** is the one to look at.
* **Performance** has a margin of error, because the working time comes from samples. A figure within that margin of 100% shows as 100%, so a machine running at full speed doesn't show 97% or 104%; hover it for the measured value and its range. With fewer than 10 working samples it shows –.
* Rates count productivity: the machine's own bonus and the recipe's research bonus. Bonus crafts only add the products that productivity applies to.

# Light enough for big factories

At most 20 machines are sampled a tick (a map setting), so the cost stays small: about 0.1 ms a tick measured with 7,000 machines, and 0.13 ms with 10,000. Above 6,000 machines each one is sampled less often than every 5 seconds, and the window says so. Everything except the sampling runs only while the window is open, and its work is spread over many ticks.

# Compared with Bottleneck

Bottleneck and its forks mark machines that are starved or blocked *right now*, with a light on each one. Factory Stats keeps each machine's history instead: how much of the last hour it was starved, which machines compete for the same ingredient, and how much each takes. They answer different questions and work side by side.

# Good to know

* **Read-only.** It never changes machines, recipes, inserters or requests.
* **Manufacturing only:** crafting machines and what their recipes use. Labs, turrets, construction and belts aren't counted, and neither is fuel: what boilers, reactors, heating towers and burner machines burn isn't a consumer in the Items tab.
* **No recyclers.** Their recipe changes with every item they take, so their figures would keep starting afresh, and recycler farms would crowd the lists. Items they make on Fulgora don't appear as made.
* Multiplayer: each player has their own window.
* Requires Factorio 2.1. Works with or without Space Age.
* No keybinding: use the shortcut-bar button.

# Map setting

**Machines sampled per tick, at most** (default 20): raise it to sample very large factories every 5 seconds, at a higher cost a tick.
