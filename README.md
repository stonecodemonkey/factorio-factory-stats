# Factory Stats

A Factorio 2.1 mod, with or without Space Age, that answers two questions the game can't: **is each crafting machine working, starved or blocked, and for how long?** and **when a machine is starved, where is its ingredient going?**

It treats every crafting machine as a workstation: its idle time is either a supply problem (starved: waiting for an ingredient) or a downstream problem (blocked: waiting for its output to be taken). Every row has a Show button (the magnifier) that takes you to the machine.

## Opening it

The **Factory Stats** button on the shortcut bar opens and closes the window. There is no keybinding by default.

## Machines tab

Every assembler, furnace, chemical plant, foundry, rocket silo and other crafting machine on the chosen surface (not recyclers):

- its state now and for how long, its availability (the time it was not down), a bar of working, starved and blocked, its performance (crafts made against its rated speed while working; within its sampling margin of 100% it shows 100%) and its crafts a minute;
- sorted by any column, most starved first by default; filtered by state now, machine, recipe, ingredient and quality, with totals for what the filters leave;
- **Info** (the list button) reads the machine at that moment: each ingredient held, what one craft needs and its use a minute, with the ones it is short of marked. Click an ingredient to see where it goes.

## Items tab

Pick an item (with its quality) or a fluid:

- **Consumers:** every machine that uses it, with how much it took a minute and its share of the surface's total, largest first;
- **Makers:** every machine that makes it, the same way, productivity included;
- **Logistic networks:** what each network holds, what robots are bringing and what requester and buffer chests ask for.

## Notes

- Read-only: it never changes machines, recipes or requests.
- Manufacturing only: fuel burned by boilers, reactors, heating towers and burner machines isn't counted. Recyclers are left out: their recipe changes with every item, and their farms would crowd the lists.
- Shares come from samples of each machine's status every 5 seconds over the last 5 minutes or the last hour; figures with fewer than 30 samples are grey. Blocked is shown in a neutral colour: in a good factory most machines are blocked most of the time, because demand is met.
- At most 20 machines are sampled a tick (map setting *Machines sampled per tick, at most*), which keeps the cost low: about 0.1 ms a tick measured with 7,000 machines and 0.13 ms with 10,000. Above 6,000 machines each is sampled less often, and the window says so.

See the [specification](docs/spec.md) for how every figure is worked out and measured.

## License

[MIT](LICENSE)
