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
  inventory = { crafter_input = 2, furnace_source = 2, assembling_machine_input = 2, rocket_silo_input = 2, furnace_result = 3, assembling_machine_output = 3 },
  relative_gui_type = { assembling_machine_gui = 1, furnace_gui = 2, rocket_silo_gui = 3 },
  relative_gui_position = { right = 1 },
  target_type = { entity = 1 },
  controllers = { remote = 1 },
  logistic_member_index = { logistic_container = 1 },
  logistic_mode = { requester = 1, buffer = 2, storage = 3 },
}
prototypes = {
  recipe = {},
  entity = setmetatable({}, { __index = function(t, k)
    -- The recycler's only crafting category is recycling (data-raw dump, 2.1).
    local cats = k == "recycler" and { recycling = true } or { crafting = true }
    return { name = k, localised_name = { "entity-name." .. k }, crafting_categories = cats }
  end }),
  item = setmetatable({}, { __index = function(t, k) return { name = k, localised_name = { "item-name." .. k } } end }),
  fluid = setmetatable({}, { __index = function(t, k) return { name = k, localised_name = { "fluid-name." .. k } } end }),
}
script = { active_mods = { base = "2.1.25" }, register_on_object_destroyed = function() return 1 end }
settings = { global = {} }
commands = { add_command = function(name, help, fn) cmds[name] = fn end }

local function recipe(name, ings, energy)
  local r = { name = name, ingredients = ings, energy = energy, products = { { type = "item", name = name, amount = 1, independent_probability = 1 } } }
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
  machine("recycler", "furnace", 3, nil, {}),   -- left out by the data layer
}
surface.find_entities_filtered = function() return list end

-- The game refuses a child named like one of LuaGuiElement's properties or methods (found in
-- game, Dec 8, 2026: a label named "name").
local GUI_RESERVED = {}
for _, k in ipairs({ "name", "type", "caption", "value", "style", "tags", "tooltip", "visible", "enabled", "children",
  "children_names", "parent", "index", "add", "clear", "destroy", "valid", "text", "state", "items", "elem_value",
  "location", "direction", "sprite", "number", "player_index", "gui", "owner", "mod", "anchor", "selected_index",
  "drag_target", "auto_center", "focus", "position", "surface", "zoom", "entity", "resize_to_sprite", "badge_text",
  "toggled", "elem_type", "elem_filters", "object_name", "word_wrap", "numeric", "locked", "help", "tabs",
  "selected_tab_index", "column_count", "ignored_by_interaction", "raise_hover_events", "game_controller_interaction",
  "show_percent_for_small_numbers", "allow_none_state", "horizontal_scroll_policy", "vertical_scroll_policy" }) do
  GUI_RESERVED[k] = true
end

local function element(spec, parent)
  if spec.name and GUI_RESERVED[spec.name] then
    error('Invalid name "' .. spec.name .. '": LuaGuiElement contains a property or method with the same name.')
  end
  local el = { valid = true, type = spec.type, name = spec.name, tags = spec.tags or {}, style = {}, children = {},
    caption = spec.caption, selected_index = spec.selected_index, items = spec.items, visible = true }
  el.add = function(s)
    assert(s.type, "add without a type")
    local c = element(s, el)
    if s.index then table.insert(el.children, s.index, c) else el.children[#el.children + 1] = c end
    return c
  end
  el.destroy = function()
    el.valid = false
    if parent then
      for i, c in ipairs(parent.children) do if c == el then table.remove(parent.children, i) break end end
    end
  end
  el.clear = function() for i = #el.children, 1, -1 do el.children[i].destroy() end end
  return setmetatable(el, { __index = function(t, k)
    for _, c in ipairs(rawget(t, "children")) do if c.name == k then return c end end
  end })
end
local players = {}
-- One logistic network: 500 plates available, a requester chest asking 200 with 40 on the way,
-- and a character's point (not a chest) that the Items tab must leave out.
local chest = { valid = true, type = "logistic-container", get_logistic_point = function(i)
  return { mode = 1, filters = { { name = "iron-plate", quality = "normal", count = 200 } },
    targeted_items_deliver = { { name = "iron-plate", quality = "normal", count = 40 } } }
end }
local character = { valid = true, type = "character", get_logistic_point = function() error("not a chest") end }
local net = { network_id = 7, requesters = { chest, character },
  cells = { { owner = { valid = true, position = { x = 10, y = 20 } } } },
  get_item_count = function(item) return item.name == "iron-plate" and 500 or 0 end }
surface.find_logistic_network_by_position = function() return net end
local player = { index = 1, valid = true, force = { name = "player", recipes = {}, logistic_networks = { nauvis = { net } } }, opened = nil, opened_gui_type = 0 }
player.print = function(s) print("print: " .. tostring(s)) end
player.surface = surface
player.connected = true
player.zoom = 0.2
player.gui_screen = element({ type = "screen" })
player.set_shortcut_toggled = function(name, on) player.toggled = on end
local relative = {}
player.gui = { screen = player.gui_screen, relative = setmetatable({}, { __index = function(t, k) if k == "add" then return function(spec) local f = { valid = true, destroy = function() relative[spec.name] = nil end } f.add = function() return {} end relative[spec.name] = f return f end end return relative[k] end }) }
game = {
  surfaces = setmetatable({ nauvis = surface }, { __index = function(t, k) if k == 1 then return surface end end }),
  get_player = function() return player end,
  players = { player },
  forces = { [1] = { index = 1, recipes = {} } },
  print = print,
}
setmetatable(game, { __index = function(t, k) if k == "tick" then return tick end error("LuaGameScript doesn't contain key " .. k) end })

function serpent_like(x)
  if type(x) ~= "table" then return tostring(x) end
  local parts = {}
  for i, v in ipairs(x) do parts[i] = serpent_like(v) end
  return "{" .. table.concat(parts, ",") .. "}"
end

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
    -- A save from before recyclers were left out (db version 1) drops them once.
    local db = storage.stats
    local model = require("stats/model")
    model.add(db, { unit = 9999, force = 1, surface = 1, name = "recycler", e = list[6] }, tick)
    local had = db.machines[9999] ~= nil
    db.version = 1
    tick = tick + 1
    collect.on_tick({ tick = tick })
    text = text .. "\nrecycler migration: " .. tostring(had and db.machines[9999] == nil and db.version == 2)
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
  run_measure = function(dev)
    local collect = require("stats/collect")
    local gui = require("gui")
    cmds["fstats-data"]({ player_index = 1, parameter = "measure" })
    for _ = 1, 601 do
      tick = tick + 1
      dev.timed("gui", gui.on_tick, { tick = tick })
      dev.timed("data", collect.on_tick, { tick = tick })
    end
    return files["factory-stats-measure.txt"] or "NO FILE"
  end,
  -- /fstats-data perf 1: one minute of every-tick reads. Machine 1 leaves working for 2 ticks
  -- in every 10, like the gaps between very short crafts.
  run_perf = function(dev)
    cmds["fstats-data"]({ player_index = 1, parameter = "perf 1" })
    for i = 1, 3601 do
      tick = tick + 1
      list[1].status = (i % 10 < 2) and 3 or 1
      if i % 10 == 9 then list[1].products_finished = list[1].products_finished + 1 end
      dev.on_tick({ tick = tick })
    end
    list[1].status = 1
    return files["factory-stats-perf.txt"] or "NO FILE"
  end,
  run_gui = function()
    local gui = require("gui")
    local out = {}
    local function find(el, pred, acc)
      acc = acc or {}
      if pred(el) then acc[#acc + 1] = el end
      for _, c in ipairs(el.children) do find(c, pred, acc) end
      return acc
    end
    local function step(n) for _ = 1, n do tick = tick + 1 gui.on_tick({ tick = tick }) end end
    gui.on_shortcut({ prototype_name = gui.SHORTCUT, player_index = 1 })
    local frame = player.gui.screen.fs_window
    assert(frame and player.toggled, "window not open")
    step(4)
    local body = frame.fs_inside.fs_pane.fs_body
    local rows = (#body.fs_table.children / 7) - 1
    out[#out + 1] = "rows " .. rows
    out[#out + 1] = "totals " .. serpent_like(body.fs_totals.caption)
    -- The refresh writes only what changed: a minute later the Now cell must still update.
    local function now_cell() return serpent_like(frame.fs_inside.fs_pane.fs_body.fs_table.children[7 + 3].caption) end
    local before = now_cell()
    step(3700)
    local after = now_cell()
    out[#out + 1] = "now cell " .. (before ~= after and "updated" or ("STUCK " .. before))
    -- Info on the starved machine (unit 2: status 3, item_ingredient_shortage).
    local infos = find(frame, function(el) return el.tags.fs == "info" end)
    local starved
    for _, b in ipairs(infos) do if b.tags.unit == 2 then starved = b end end
    assert(starved, "no Info button for unit 2")
    gui.on_click({ element = starved, player_index = 1 })
    local info = body.fs_info
    assert(info, "no Info panel")
    local texts = find(info, function(el) return el.caption ~= nil end)
    for _, t in ipairs(texts) do out[#out + 1] = "info " .. serpent_like(t.caption) end
    -- Show, sort, filters, the refresh, close.
    gui.on_click({ element = infos[1], player_index = 1 })
    local show = find(frame, function(el) return el.tags.fs == "show" end)[1]
    gui.on_click({ element = show, player_index = 1 })
    local head = find(frame, function(el) return el.tags.fs == "sort" and el.tags.key == "performance" end)[1]
    gui.on_click({ element = head, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    local dd = find(frame, function(el) return el.tags.fs == "now-state" end)[1]
    dd.selected_index = 3
    gui.on_selection({ element = dd, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    out[#out + 1] = "starved now " .. serpent_like(frame.fs_inside.fs_pane.fs_body.fs_totals.caption)
    local ing = find(frame, function(el) return el.tags.fs == "ingredient" end)[1]
    ing.elem_value = { type = "fluid", name = "petroleum-gas" }
    gui.on_elem_changed({ element = ing, player_index = 1 })
    frame = player.gui.screen.fs_window
    local dd2 = find(frame, function(el) return el.tags.fs == "now-state" end)[1]
    dd2.selected_index = 1
    gui.on_selection({ element = dd2, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    out[#out + 1] = "petroleum users " .. serpent_like(frame.fs_inside.fs_pane.fs_body.fs_totals.caption)
    -- The Items tab: pick iron plates, then arrive from an ingredient in Info.
    local tab = find(frame, function(el) return el.tags.fs == "tab" and el.tags.tab == "items" end)[1]
    gui.on_click({ element = tab, player_index = 1 })
    frame = player.gui.screen.fs_window
    out[#out + 1] = "items empty " .. serpent_like(frame.fs_inside.fs_pane.fs_body.fs_totals.caption)
    local pick = find(frame, function(el) return el.tags.fs == "item-pick" and el.tags.kind == "item" end)[1]
    pick.elem_value = { name = "iron-plate", quality = "normal" }
    gui.on_elem_changed({ element = pick, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    local ib = frame.fs_inside.fs_pane.fs_body
    out[#out + 1] = "items " .. serpent_like(ib.fs_totals.caption)
    out[#out + 1] = "used head " .. serpent_like(ib.fs_items.fs_used_box.fs_head.caption)
    out[#out + 1] = "used rows " .. ((#ib.fs_items.fs_used_box.fs_side.children / 5) - 1)
    local logi = find(ib.fs_items.fs_logistics_box, function(el) return el.type == "label" end)
    local texts = {}
    for _, l in ipairs(logi) do texts[#texts + 1] = serpent_like(l.caption) end
    out[#out + 1] = "logistics " .. table.concat(texts, " ")
    local info = find(frame, function(el) return el.tags.fs == "info" and el.tags.unit == 2 end)[1]
    gui.on_click({ element = info, player_index = 1 })
    local link = find(frame, function(el) return el.tags.fs == "item" end)[1]
    assert(link, "no ingredient link in Info")
    gui.on_click({ element = link, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    logi = find(frame.fs_inside.fs_pane.fs_body.fs_items.fs_logistics_box, function(el) return el.type == "label" end)
    texts = {}
    for _, l in ipairs(logi) do texts[#texts + 1] = serpent_like(l.caption) end
    out[#out + 1] = "from info " .. table.concat(texts, " ")
    -- A rare-quality pick finds nothing (every fake machine runs at normal).
    pick = find(frame, function(el) return el.tags.fs == "item-pick" and el.tags.kind == "item" end)[1]
    pick.elem_value = { name = "iron-plate", quality = "rare" }
    gui.on_elem_changed({ element = pick, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    out[#out + 1] = "rare used " .. serpent_like(frame.fs_inside.fs_pane.fs_body.fs_items.fs_used_box.fs_head.caption)
    local fp = find(frame, function(el) return el.tags.fs == "item-pick" and el.tags.kind == "fluid" end)[1]
    fp.elem_value = "petroleum-gas"
    gui.on_elem_changed({ element = fp, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    out[#out + 1] = "gas used " .. serpent_like(frame.fs_inside.fs_pane.fs_body.fs_items.fs_used_box.fs_head.caption)
    local back = find(frame, function(el) return el.tags.fs == "tab" and el.tags.tab == "machines" end)[1]
    gui.on_click({ element = back, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    out[#out + 1] = "machines again " .. tostring(frame.fs_inside.fs_pane.fs_body.fs_table ~= nil)
    local qp = find(frame, function(el) return el.tags.fs == "quality" end)[1]
    qp.elem_value = "rare"
    gui.on_elem_changed({ element = qp, player_index = 1 })
    step(4)
    frame = player.gui.screen.fs_window
    out[#out + 1] = "rare machines " .. serpent_like(frame.fs_inside.fs_pane.fs_body.fs_totals.caption)
    step(400)
    gui.on_closed({ element = frame, player_index = 1 })
    assert(not player.gui.screen.fs_window and not player.toggled, "window not closed")
    out[#out + 1] = "closed"
    return table.concat(out, "\n")
  end,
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
    for must in ("Machines: 5", "assembling-machine-3", "Most starved machines", "recycler migration: true"):
        if must not in text:
            sys.exit(f"FAIL: data layer report lacks {must!r}")
    gui_text = fake.run_gui()
    print(gui_text)
    for must in ("rows 5", "now cell updated", "info {fs.info-is-short}", "fs.info-short-of", "starved now {fs.totals,3,", "petroleum users {fs.totals,1,", "items empty {fs.items-pick}", "items {fs.items-summary,", "used rows 3", "{fs.logi-id,7} 500 40 200 1", "{fs.logi-this-machine,7}", "machines again true", "rare used {fs.items-used-head,0,", "gas used {fs.items-used-head,1,", "rare machines {fs.none}", "closed"):
        if must not in gui_text:
            sys.exit(f"FAIL: window run lacks {must!r}")
    measure = fake.run_measure(dev)
    print(measure)
    for must in ("Data layer, average a tick", "Machines list, no filter, sort starved", "Items lists, iron-plate", "Logistics read, copper-cable", "storage.stats"):
        if must not in measure:
            sys.exit(f"FAIL: measure lacks {must!r}")
    perf = fake.run_perf(dev)
    print(perf)
    for must in ("Factory Stats performance check", "over  [gps=", "gaps 360, 719 ticks", "item_ingredient_shortage 719", "Averages by group"):
        if must not in perf:
            sys.exit(f"FAIL: perf check lacks {must!r}")
    print("OK: the probe ran to its report, the data layer ran for 20 minutes, the window worked, the measure ran, and the perf check ran")


if __name__ == "__main__":
    main()
