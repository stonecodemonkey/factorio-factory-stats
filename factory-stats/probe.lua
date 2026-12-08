-- Milestone 0 probe (development only; spec section 11).
--
-- Read-only: it watches the crafting machines already in the save and writes what it sees
-- to script-output. It builds nothing, gives nothing and changes no force, so it can run
-- in the player's own factory.
--
--   /fstats-probe [seconds]   census, read costs, then samples every machine for the
--                             given time (default 120 s) and writes factory-stats-probe.txt
--   /fstats-probe stop        ends a run early and writes the report
--   /fstats-probe clear       removes the probe's test buttons from machine windows
--
-- While the test buttons are on, opening a machine and clicking its Factory Stats button
-- are logged to factory-stats-probe-gui.txt.
local M = {}

local TYPES = { "assembling-machine", "furnace", "rocket-silo" }
local PERIOD = 300          -- ticks between two samples of one machine (5 s), as in spec section 7
local DEFAULT_SECONDS = 120
local WATCH_EACH = 20       -- machines with and without productivity read every tick
local MIN_CRAFT_TICKS = 15  -- watched machines need crafts this long, so no craft is missed
local EXAMPLES = 40
local BENCH_MAX = 20000     -- machines read per cost measurement
local FILE = "factory-stats-probe.txt"
local GUI_FILE = "factory-stats-probe-gui.txt"
local ANCHOR_NAME = "factory_stats_probe_anchor"

-- The run lives outside storage: profilers can't be saved, and a probe needn't survive a
-- reload (a save and load mid-run simply ends it, with no report).
local RUN = nil

-- Spec section 5.2, draft 1. Anything not listed is reported as Other.
local STATE_OF = {
  working = "working", normal = "working", low_power = "working",
  preparing_rocket_for_launch = "working", launching_rocket = "working",
  item_ingredient_shortage = "starved", fluid_ingredient_shortage = "starved",
  no_ingredients = "starved", no_input_fluid = "starved",
  waiting_for_source_items = "starved", missing_required_fluid = "starved",
  full_output = "blocked", full_burnt_result_output = "blocked",
  waiting_for_space_in_destination = "blocked", waiting_to_launch_rocket = "blocked",
  no_power = "down", no_fuel = "down", no_recipe = "down", recipe_not_researched = "down",
  disabled_by_control_behavior = "down", disabled_by_script = "down",
  marked_for_deconstruction = "down", frozen = "down",
  not_plugged_in_electric_network = "down", recharging_after_power_outage = "down", paused = "down", disabled = "down",
}

local function status_names()
  local t = {}
  for k, v in pairs(defines.entity_status) do t[v] = k end
  return t
end

local function nm(x)
  if x == nil then return "normal" end
  if type(x) == "string" then return x end
  return x.name or "?"
end

local function gps(e)
  return string.format("[gps=%d,%d,%s]", math.floor(e.position.x), math.floor(e.position.y), e.surface.name)
end

-- A property read that may not exist on every machine type (2.1 raises an error for some,
-- such as fluidbox on a machine without fluid boxes). Returns nil instead.
local function get(e, key)
  local ok, v = pcall(function() return e[key] end)
  if ok then return v end
  return nil
end

local function inc(t, k, n)
  t[k] = (t[k] or 0) + (n or 1)
end

local function sorted_keys(t, by_value)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  if by_value then
    table.sort(keys, function(a, b) if t[a] ~= t[b] then return t[a] > t[b] end return a < b end)
  else
    table.sort(keys)
  end
  return keys
end

-- Which inventory define holds a machine's ingredients. 2.0 had one per type; a later
-- version may have one shared name. The probe reports which it found.
local function input_define(kind)
  local d = defines.inventory
  if d.crafter_input then return "crafter_input", d.crafter_input end
  if kind == "furnace" then return "furnace_source", d.furnace_source end
  if kind == "rocket-silo" and d.rocket_silo_input then return "rocket_silo_input", d.rocket_silo_input end
  return "assembling_machine_input", d.assembling_machine_input
end

local function input_inventory(e)
  local _, id = input_define(e.type)
  return id and e.get_inventory(id)
end

-- The machine's recipe and its quality, and where they came from.
local function recipe_of(e)
  local ok, r, q = pcall(e.get_recipe)
  if ok and r then return r, q, "get_recipe" end
  if e.type == "furnace" then
    local okp, prev = pcall(function() return e.previous_recipe end)
    if okp and prev then
      local pr = prev.name or prev[1]
      if type(pr) == "string" then pr = prototypes.recipe[pr] end
      if pr then return pr, prev.quality, "previous_recipe" end
    end
  end
  return nil
end

-- A fluid storage's production type ("input", "output", "input-output", "none"), or "?".
local function box_kind(e, i)
  local ok, p = pcall(e.get_fluid_box_prototype, i)
  if not ok or not p then return "?" end
  if p.object_name ~= "LuaFluidBoxPrototype" and p[1] then p = p[1] end
  return tostring(p.production_type)
end

-- Each ingredient with what the machine holds of it; those under one craft's worth are short.
local function ingredients_check(e, recipe, quality)
  local short, have = {}, {}
  local inv = input_inventory(e)
  local q = nm(quality)
  for _, ing in pairs(recipe.ingredients) do
    local n = 0
    if ing.type == "item" then
      if inv then
        local ok, c = pcall(inv.get_item_count, { name = ing.name, quality = q })
        if not ok then c = inv.get_item_count(ing.name) end
        n = c
      end
    else
      -- 2.1: no LuaFluidBox; fluid storages are read by index from the entity.
      for i = 1, get(e, "fluids_count") or 0 do
        if box_kind(e, i) ~= "output" then
          local f = e.get_fluid(i)
          if f and f.name == ing.name then n = n + f.amount end
        end
      end
    end
    if n < ing.amount then short[#short + 1] = ing.name end
    have[#have + 1] = string.format("%s %g/%g", ing.name, math.floor(n * 10 + 0.5) / 10, ing.amount)
  end
  return short, have
end

local function fluidbox_layout(e)
  local n = get(e, "fluids_count")
  if not n then return "fluids_count unreadable" end
  local parts = {}
  for i = 1, n do
    local f = e.get_fluid(i)
    parts[#parts + 1] = string.format("%d:%s(%s)", i, box_kind(e, i), f and (f.name .. " " .. math.floor(f.amount)) or "empty")
  end
  return n == 0 and "none" or table.concat(parts, " ")
end

local function say(player, text)
  if player and player.valid then player.print("Factory Stats probe: " .. text) else game.print("Factory Stats probe: " .. text) end
end

-- One profiled pass of fn over the list; the profiler ends up as the average per read.
-- Each read is guarded with pcall, whose own cost is measured separately (bench of a no-op).
-- Returns the profiler, the count, and the machine names the read failed on.
local function bench(list, fn)
  local n = math.min(#list, BENCH_MAX)
  local failed = {}
  local p = helpers.create_profiler()
  for i = 1, n do
    local e = list[i]
    if e.valid then
      local ok, err = pcall(fn, e)
      if not ok and not failed[e.name] then failed[e.name] = (tostring(err):gsub("\n.*", "")) end
    end
  end
  p.stop()
  if n > 0 then p.divide(n) end
  local parts = {}
  for _, name in ipairs(sorted_keys(failed)) do parts[#parts + 1] = name .. " (" .. failed[name] .. ")" end
  return p, n, #parts > 0 and ("  FAILED on: " .. table.concat(parts, "; ")) or ""
end

---------------------------------------------------------------------------------------------
-- The run

local function start(player, seconds)
  local force = player.force
  local lines = {}
  local function out(...) lines[#lines + 1] = { "", ... } end

  out("Factory Stats probe, milestone 0. Read-only.")
  out(string.format("Tick %d, Factorio %s, run of %d s, one sample per machine every %d ticks.",
    game.tick, script.active_mods.base or "?", seconds, PERIOD))
  out("")

  -- Census, timed: this is the one full scan the mod would make at install.
  local list, census = {}, {}
  local find = helpers.create_profiler()
  for _, surface in pairs(game.surfaces) do
    local found = surface.find_entities_filtered({ type = TYPES, force = force })
    for _, e in pairs(found) do
      list[#list + 1] = e
      census[surface.name] = census[surface.name] or {}
      inc(census[surface.name], e.name)
    end
  end
  find.stop()
  out("== Census ==")
  out("Crafting machines of force ", force.name, ": ", tostring(#list), ". Finding them on every surface took ", find, ".")
  for _, sname in ipairs(sorted_keys(census)) do
    local parts = {}
    for _, n in ipairs(sorted_keys(census[sname], true)) do parts[#parts + 1] = n .. " " .. census[sname][n] end
    out("  ", sname, ": ", table.concat(parts, ", "))
  end
  out("")

  -- What the API offers.
  out("== API ==")
  local sn = status_names()
  local all = {}
  for v, k in pairs(sn) do all[#all + 1] = { v, k } end
  table.sort(all, function(a, b) return a[1] < b[1] end)
  local st = {}
  for _, p in ipairs(all) do st[#st + 1] = p[2] .. "=" .. p[1] end
  out("defines.entity_status: ", table.concat(st, ", "))
  local inv = {}
  for k, v in pairs(defines.inventory) do
    if k:find("input") or k:find("source") or k:find("crafter") or k:find("result") or k:find("output") then inv[#inv + 1] = k .. "=" .. v end
  end
  table.sort(inv)
  out("defines.inventory (input and output names): ", table.concat(inv, ", "))
  for _, kind in ipairs(TYPES) do
    out("  ", kind, " ingredients read from defines.inventory.", (input_define(kind)))
  end
  out("")

  -- Read costs, over the whole list.
  out("== Cost of one read (average over up to ", tostring(BENCH_MAX), " machines) ==")
  local p, n, f = bench(list, function() end)
  out("pcall alone (included in every figure below): ", p, "  (", tostring(n), " reads)")
  p, n, f = bench(list, function(e) local _ = e.status end)
  out("status: ", p, f)
  p, n, f = bench(list, function(e) local _ = e.get_recipe() end)
  out("get_recipe(): ", p, f)
  p, n, f = bench(list, function(e) local _ = e.products_finished end)
  out("products_finished: ", p, f)
  p, n, f = bench(list, function(e) local _ = e.crafting_speed end)
  out("crafting_speed: ", p, f)
  p, n, f = bench(list, function(e) local _ = e.crafting_progress end)
  out("crafting_progress: ", p, f)
  p, n, f = bench(list, function(e) local i = input_inventory(e); if i then local _ = i.get_contents() end end)
  out("input inventory get_contents(): ", p, f)
  p, n, f = bench(list, function(e) for i = 1, e.fluids_count do local _ = e.get_fluid(i) end end)
  out("all fluid storages (fluids_count, get_fluid each): ", p, f)
  p, n, f = bench(list, function(e) for i = 1, e.fluids_count do local _ = box_kind(e, i) end end)
  out("all fluid storages' production type: ", p, f)
  p, n, f = bench(list, function(e) local r, q = recipe_of(e); if r then ingredients_check(e, r, q) end end)
  out("naming the missing ingredient (recipe plus inputs): ", p, f)
  out("")

  -- Machines read every tick, to see whether products_finished counts crafts, products or
  -- productivity bonus crafts.
  local watch, with_prod, without = {}, 0, 0
  for _, e in ipairs(list) do
    if with_prod >= WATCH_EACH and without >= WATCH_EACH then break end
    if e.valid and get(e, "status") == defines.entity_status.working then
      local r = recipe_of(e)
      local speed = get(e, "crafting_speed")
      if r and speed and speed > 0 and r.energy / speed * 60 >= MIN_CRAFT_TICKS then
        local prod = (get(e, "productivity_bonus") or 0) > 0
        if (prod and with_prod < WATCH_EACH) or (not prod and without < WATCH_EACH) then
          if prod then with_prod = with_prod + 1 else without = without + 1 end
          watch[#watch + 1] = {
            e = e, recipe = r.name, prod = get(e, "productivity_bonus") or 0,
            recipe_prod = (function()
              local ok, v = pcall(function() return force.recipes[r.name].productivity_bonus end)
              return ok and v or 0
            end)(),
            pf = get(e, "products_finished") or 0, progress = get(e, "crafting_progress") or 0,
            bonus = get(e, "bonus_progress") or 0,
            crafts = 0, bonus_crafts = 0, where = gps(e), name = e.name,
            products = #r.products > 0 and (r.products[1].amount or r.products[1].amount_max or 1) or 0,
          }
        end
      end
    end
  end

  RUN = {
    player = player.index, force = force.name, list = list, next = 1,
    per_tick = math.max(1, math.ceil(#list / PERIOD)),
    start = game.tick, stop = game.tick + seconds * 60,
    lines = lines, status_names = sn,
    counts = {},          -- machine name -> status name -> samples
    samples = 0, sample_ticks = 0,
    profiler = helpers.create_profiler(true),
    starved = {}, starved_shortfalls = {}, idle_furnaces = {}, layouts = {}, errors = {}, shown = {}, per_name = {},
    watch = watch,
  }
  say(player, string.format("watching %d crafting machines for %d s (%d samples a tick, %d machines read every tick). Keep playing; the report goes to script-output/%s.",
    #list, seconds, RUN.per_tick, #watch, FILE))
end

local function sample(run, e)
  local name = e.name
  local status = run.status_names[e.status] or ("unknown " .. tostring(e.status))
  run.counts[name] = run.counts[name] or {}
  inc(run.counts[name], status)
  run.samples = run.samples + 1

  if not run.layouts[name] then run.layouts[name] = fluidbox_layout(e) end

  local state = STATE_OF[status]
  if state == "starved" then
    local r, q, from = recipe_of(e)
    if r then
      local short, have = ingredients_check(e, r, q)
      inc(run.starved_shortfalls, #short == 0 and "none found" or (#short == 1 and "one" or "several"))
      run.per_name[name] = run.per_name[name] or 0
      if #run.starved < EXAMPLES and run.per_name[name] < 3 and not run.shown["s" .. (e.unit_number or gps(e))] then
        run.per_name[name] = run.per_name[name] + 1
        run.shown["s" .. (e.unit_number or gps(e))] = true
        run.starved[#run.starved + 1] = string.format("%s %s, %s (%s, %s): status %s; short of %s; holds %s",
          name, gps(e), r.name, nm(q), from, status, #short == 0 and "NOTHING" or table.concat(short, ", "), table.concat(have, ", "))
      end
    else
      inc(run.starved_shortfalls, "no recipe found")
    end
  end
  if e.type == "furnace" and #run.idle_furnaces < EXAMPLES and state ~= "working"
      and not run.shown["f" .. (e.unit_number or gps(e))] then
    run.shown["f" .. (e.unit_number or gps(e))] = true
    local okc, cur = pcall(e.get_recipe)
    local okp, prev = pcall(function() return e.previous_recipe end)
    local prev_text = "nil"
    if okp and prev then prev_text = nm(prev.name or prev[1]) .. " (" .. nm(prev.quality) .. ")" end
    run.idle_furnaces[#run.idle_furnaces + 1] = string.format("%s %s: status %s; get_recipe %s; previous_recipe %s",
      name, gps(e), status, okc and cur and cur.name or "nil", okp and prev_text or "error")
  end
end

local function finish()
  local run = RUN
  if not run or run.done then return end
  run.done = true
  local lines = run.lines
  local function out(...) lines[#lines + 1] = { "", ... } end
  local ticks = game.tick - run.start

  out("== Sampling ==")
  run.profiler.stop()
  if ticks > 0 then run.profiler.divide(ticks) end
  out(string.format("%d samples over %d ticks, %d machines a tick. Average cost a tick: ", run.samples, ticks, run.per_tick), run.profiler, ".")
  out("")

  if next(run.errors) then
    out("Samples that raised an error:")
    for _, k in ipairs(sorted_keys(run.errors, true)) do out("  ", k, " (", tostring(run.errors[k]), " times)") end
  else
    out("No sample raised an error.")
  end
  out("")

  out("== Statuses seen, per machine (share of its samples) ==")
  local other = {}
  for _, name in ipairs(sorted_keys(run.counts)) do
    local c, total = run.counts[name], 0
    for _, v in pairs(c) do total = total + v end
    local parts = {}
    for _, s in ipairs(sorted_keys(c, true)) do
      parts[#parts + 1] = string.format("%s %d%%", s, math.floor(c[s] * 100 / total + 0.5))
      if not STATE_OF[s] then inc(other, s, c[s]) end
    end
    out("  ", name, " (", tostring(total), "): ", table.concat(parts, ", "))
  end
  if next(other) then
    local parts = {}
    for _, s in ipairs(sorted_keys(other, true)) do parts[#parts + 1] = s .. " " .. other[s] end
    out("Statuses not in the spec's table (Other): ", table.concat(parts, ", "))
  else
    out("Every status seen is in the spec's table.")
  end
  out("")

  out("== products_finished against crafts seen (machines read every tick) ==")
  out("Crafts are counted when crafting_progress falls, bonus crafts when bonus_progress falls.")
  for _, w in ipairs(run.watch) do
    if w.e.valid then
      local delta = (get(w.e, "products_finished") or 0) - w.pf
      out(string.format("  %s %s %s, productivity: entity +%d%%, recipe research +%d%%; %g per craft: crafts %d, bonus %d, products_finished +%d",
        w.name, w.where, w.recipe, math.floor(w.prod * 100 + 0.5), math.floor(w.recipe_prod * 100 + 0.5),
        w.products, w.crafts, w.bonus_crafts, delta))
    end
  end
  out("")

  out("== Starved machines: naming the missing ingredient ==")
  local parts = {}
  for _, k in ipairs(sorted_keys(run.starved_shortfalls, true)) do parts[#parts + 1] = k .. " " .. run.starved_shortfalls[k] end
  out("Starved samples, by how many ingredients were short: ", #parts > 0 and table.concat(parts, ", ") or "none")
  for _, s in ipairs(run.starved) do out("  ", s) end
  out("")

  out("== Furnaces not working: their recipe ==")
  for _, s in ipairs(run.idle_furnaces) do out("  ", s) end
  out("")

  out("== Fluid boxes (index:production_type), first machine of each kind ==")
  for _, name in ipairs(sorted_keys(run.layouts)) do out("  ", name, ": ", run.layouts[name]) end

  helpers.write_file(FILE, "")
  for _, l in ipairs(lines) do
    helpers.write_file(FILE, l, true)
    helpers.write_file(FILE, "\n", true)
  end
  local player = game.get_player(run.player)
  say(player, "report written to script-output/" .. FILE .. ".")
  RUN = nil
end

function M.on_tick(e)
  local run = RUN
  if not run then return end
  if e.tick >= run.stop then return finish() end

  -- The machines read every tick.
  for _, w in ipairs(run.watch) do
    local m = w.e
    if m.valid then
      local p, b = get(m, "crafting_progress") or 0, get(m, "bonus_progress") or 0
      if p < w.progress then w.crafts = w.crafts + 1 end
      if b < w.bonus then w.bonus_crafts = w.bonus_crafts + 1 end
      w.progress, w.bonus = p, b
    end
  end

  -- The round robin, timed: this is the mod's always-on cost.
  run.profiler.restart()
  local list, n = run.list, #run.list
  for _ = 1, run.per_tick do
    if n == 0 then break end
    local m = list[run.next]
    run.next = run.next % n + 1
    if m.valid then
      local ok, err = pcall(sample, run, m)
      if not ok then
        local k = m.name .. ": " .. (tostring(err):gsub("\n.*", ""))
        inc(run.errors, k)
      end
    end
  end
  run.profiler.stop()
end

---------------------------------------------------------------------------------------------
-- GUI checks: a button on machine windows, and the keybinding

local ANCHORS = { "assembling_machine_gui", "furnace_gui", "rocket_silo_gui" }

local function gui_log(text)
  helpers.write_file(GUI_FILE, string.format("tick %d: %s\n", game.tick, text), true)
end

local function add_anchors(player)
  for _, g in ipairs(ANCHORS) do
    local name = ANCHOR_NAME .. "_" .. g
    if player.gui.relative[name] then player.gui.relative[name].destroy() end
    local ok, err = pcall(function()
      local f = player.gui.relative.add({
        type = "frame", name = name, caption = "Factory Stats",
        anchor = { gui = defines.relative_gui_type[g], position = defines.relative_gui_position.right },
      })
      f.add({ type = "button", name = "factory_stats_probe_button", caption = "Factory Stats", tags = { anchor = g } })
    end)
    gui_log(ok and ("anchor added to " .. g) or ("anchor on " .. g .. " failed: " .. tostring(err)))
  end
end

local function clear_anchors(player)
  for _, g in ipairs(ANCHORS) do
    local f = player.gui.relative[ANCHOR_NAME .. "_" .. g]
    if f then f.destroy() end
  end
end

function M.on_gui_click(e)
  if e.element and e.element.valid and e.element.name == "factory_stats_probe_button" then
    local player = game.get_player(e.player_index)
    local opened = player.opened
    local what = (opened and opened.object_name == "LuaEntity") and (opened.name .. " " .. gps(opened)) or tostring(player.opened_gui_type)
    gui_log("Factory Stats button clicked (anchor " .. tostring(e.element.tags.anchor) .. ") with " .. what .. " open")
    player.print("Factory Stats probe: button click logged.")
  end
end

function M.on_gui_opened(e)
  local ent = e.entity
  if ent and ent.valid and (ent.type == "assembling-machine" or ent.type == "furnace" or ent.type == "rocket-silo") then
    gui_log("opened " .. ent.name .. " (" .. ent.type .. ") " .. gps(ent) .. ", gui_type " .. tostring(e.gui_type))
  end
end

function M.on_toggle(e)
  gui_log("keybinding Ctrl + Shift + F pressed")
  local player = game.get_player(e.player_index)
  if player then player.print("Factory Stats probe: Ctrl + Shift + F logged. Did anything else happen?") end
end

function M.register()
  commands.add_command("fstats-probe", "Development, read-only: watches the crafting machines in this save and writes script-output/" .. FILE .. ". /fstats-probe [seconds] | stop | clear", function(cmd)
    local player = cmd.player_index and game.get_player(cmd.player_index)
    if not player then return end
    local arg = cmd.parameter and cmd.parameter:match("^%s*(.-)%s*$") or ""
    if arg == "stop" then
      if RUN then finish() else say(player, "no run in progress.") end
      return
    end
    if arg == "clear" then
      clear_anchors(player)
      say(player, "test buttons removed from machine windows.")
      return
    end
    if RUN then
      say(player, "a run is already in progress; /fstats-probe stop ends it.")
      return
    end
    local seconds = tonumber(arg) or DEFAULT_SECONDS
    helpers.write_file(GUI_FILE, "Factory Stats probe: GUI checks\n")
    add_anchors(player)
    start(player, seconds)
  end)
end

return M
