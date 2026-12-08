"""Dry run of the milestone 0 probe against a tiny fake game (lupa, Lua 5.2).

It catches Lua errors and nil reads before an in-game run; it does not check the game's
own behaviour. Run: python tests/probe_smoke.py
"""
import pathlib
import sys

from lupa import lua52

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD = ROOT / "factory-stats"

FAKE = r"""
local files = {}
local cmds = {}
local tick = 0
storage = {}
local function profiler()
  local p = {}
  function p.stop() end
  function p.restart() end
  function p.reset() end
  function p.divide() end
  return p
end
helpers = {
  create_profiler = profiler,
  write_file = function(name, data, append)
    if type(data) == "table" then
      local parts = {}
      for i = 2, #data do parts[#parts + 1] = type(data[i]) == "table" and "<profiler>" or tostring(data[i]) end
      data = table.concat(parts)
    end
    files[name] = (append and files[name] or "") .. data
  end,
}
defines = {
  entity_status = { working = 1, no_power = 2, item_ingredient_shortage = 3, full_output = 4, fluid_ingredient_shortage = 5, no_recipe = 6, something_new = 7 },
  inventory = { furnace_source = 2, assembling_machine_input = 2, rocket_silo_input = 2, furnace_result = 3, assembling_machine_output = 3 },
  relative_gui_type = { assembling_machine_gui = 1, furnace_gui = 2, rocket_silo_gui = 3 },
  relative_gui_position = { right = 1 },
  target_type = { entity = 1 },
}
prototypes = { recipe = {} }
script = { active_mods = { base = "2.1.25" }, register_on_object_destroyed = function() return 1 end }
settings = { global = {} }
commands = { add_command = function(name, help, fn) cmds[name] = fn end }

local function recipe(name, ings, energy)
  local r = { name = name, ingredients = ings, energy = energy, products = { { amount = 1 } } }
  prototypes.recipe[name] = r
  return r
end
local gear = recipe("iron-gear-wheel", { { type = "item", name = "iron-plate", amount = 2 } }, 0.5)
local plastic = recipe("plastic-bar", { { type = "item", name = "coal", amount = 1 }, { type = "fluid", name = "petroleum-gas", amount = 20 } }, 1)
local smelt = recipe("iron-plate", { { type = "item", name = "iron-ore", amount = 1 } }, 3.2)

local surface = { name = "nauvis", index = 1 }
local function inventory(contents)
  return {
    get_item_count = function(item) local n = type(item) == "table" and item.name or item return contents[n] or 0 end,
    get_contents = function() return {} end,
  }
end
local next_unit = 0
local function machine(name, kind, status, r, contents, fluid, prod)
  next_unit = next_unit + 1
  local e = {
    unit_number = next_unit,
    valid = true, name = name, type = kind, status = status, surface = surface, position = { x = 1.5, y = 2.5 },
    products_finished = 10, crafting_speed = 1.25, crafting_progress = 0.5, bonus_progress = 0, productivity_bonus = prod or 0,
    object_name = "LuaEntity", force = { index = 1, recipes = {} },
  }
  e.get_recipe = function() return r, r and "normal" or nil end
  e.get_inventory = function() return inventory(contents or {}) end
  local mt = {}
  -- 2.1: no LuaFluidBox; fluid storages by index. Reading fluidbox is an error.
  e.fluids_count = fluid and 1 or 0
  e.get_fluid = function(i) return fluid end
  e.get_fluid_box_prototype = function(i) return { object_name = "LuaFluidBoxPrototype", production_type = "input" } end
  -- previous_recipe exists on furnaces only (it is nil when the furnace never had one).
  mt.__index = function(t, k)
    if k == "fluidbox" or (k == "previous_recipe" and kind ~= "furnace") then error("LuaEntity doesn't contain key " .. k) end
  end
  return setmetatable(e, mt)
end
local list = {
  machine("assembling-machine-3", "assembling-machine", 1, gear, { ["iron-plate"] = 10 }, nil, 0.4),
  machine("assembling-machine-3", "assembling-machine", 3, gear, {}),
  machine("chemical-plant", "chemical-plant" and "assembling-machine", 5, plastic, { coal = 5 }, { name = "petroleum-gas", amount = 3 }),
  machine("electric-furnace", "furnace", 3, nil, {}),
  machine("assembling-machine-2", "assembling-machine", 7, gear, {}),
}
surface.find_entities_filtered = function() return list end

local players = {}
local player = { index = 1, valid = true, force = { name = "player", recipes = {} }, opened = nil, opened_gui_type = 0 }
player.print = function(s) print("print: " .. s) end
local relative = {}
player.gui = { relative = setmetatable({}, { __index = function(t, k) if k == "add" then return function(spec) local f = { valid = true, destroy = function() relative[spec.name] = nil end } f.add = function() return {} end relative[spec.name] = f return f end end return relative[k] end }) }
game = {
  surfaces = setmetatable({ nauvis = surface }, { __index = function(t, k) if k == 1 then return surface end end }),
  get_player = function() return player end,
  print = print,
}
setmetatable(game, { __index = function(t, k) if k == "tick" then return tick end error("LuaGameScript doesn't contain key " .. k) end })

return {
  run_collect = function(ticks)
    local collect = require("stats/collect")
    local report = require("stats/report")
    collect.db()
    collect.scan_all()
    for _ = 1, ticks do
      tick = tick + 1
      for _, m in ipairs(list) do m.products_finished = m.products_finished + (m.status == 1 and 1 or 0) end
      collect.on_tick({ tick = tick })
    end
    local text = report.text(storage.stats, tick, 60, function() return "here" end, {})
    return text
  end,
  run = function(arg) cmds["fstats-probe"]({ player_index = 1, parameter = arg }) end,
  advance = function(dev, n)
    for _ = 1, n do
      tick = tick + 1
      for _, m in ipairs(list) do m.crafting_progress = (m.crafting_progress + 0.3) % 1 end
      dev.on_tick({ tick = tick })
    end
  end,
  files = files,
}
"""


def main():
    lua = lua52.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(f'package.path = "{MOD.as_posix()}/?.lua;" .. package.path')
    fake = lua.execute(FAKE)
    dev = lua.eval('require("devtools")')
    fake.run("2")
    fake.advance(dev, 2 * 60 + 5)
    report = fake.files["factory-stats-probe.txt"]
    print(report)
    print("--- gui file ---")
    print(fake.files["factory-stats-probe-gui.txt"])
    for must in ("== Census ==", "== Sampling ==", "No sample raised an error", "something_new", "short of iron-plate", "petroleum-gas 3/20", "1:input(petroleum-gas 3)"):
        if must not in report:
            sys.exit(f"FAIL: report lacks {must!r}")
    print("OK: the probe ran to its report")
    text = fake.run_collect(20 * 3600)
    print(text)
    for must in ("Machines: 5", "assembling-machine-3", "Most starved machines"):
        if must not in text:
            sys.exit(f"FAIL: data layer report lacks {must!r}")
    print("OK: the probe ran to its report, and the data layer ran for 20 minutes")


if __name__ == "__main__":
    main()
