-- Development tools. Commands are for development only; players use the GUI.
-- A release build will replace this file with a stub returning {} (never nil:
-- require turns nil into true) and leave out the modules only it loads.
local collect = require("stats/collect")
local report = require("stats/report")
local probe = require("probe")
local scenes = require("scenes")
local stress = require("stress")
local kit = require("kit")
local views = require("stats/views")
local model = require("stats/model")
local gui = require("gui")
local perfcheck = require("perfcheck")

local FILE = "factory-stats-data.txt"

local function where(m)
  local e = m.e
  if not (e and e.valid) then return "(gone)" end
  return string.format("[gps=%d,%d,%s]", math.floor(e.position.x), math.floor(e.position.y), e.surface.name)
end

-- /fstats-data measure (read-only, any save): 10 s of the data layer's tick and of the
-- window's (open it first to time its refreshes), then single runs of each window job done
-- whole in one tick on the player's surface, and the size of storage.stats. Profilers can't be
-- saved: a reload part-way ends the run without a report.
local timing = nil
local MEASURE_FILE = "factory-stats-measure.txt"
local RUNS = 3

local function put(parts, append)
  helpers.write_file(MEASURE_FILE, parts, append)
  helpers.write_file(MEASURE_FILE, "\n", true)
end

-- Runs fn RUNS times, each under its own profiler, and writes one line.
local function runs(title, fn)
  local line = { "", title, ":" }
  local result
  for _ = 1, RUNS do
    local p = helpers.create_profiler()
    result = fn()
    p.stop()
    line[#line + 1] = "  "
    line[#line + 1] = p
  end
  put(line, true)
  return result
end

local function single_runs(player)
  local db = collect.db()
  local surface = player.surface.index
  local now = game.tick
  local on_surface = 0
  for _, m in pairs(db.machines) do if m.surface == surface then on_surface = on_surface + 1 end end
  put({ "", "Single runs on ", player.surface.name, " (", tostring(on_surface), " of ", tostring(#db.list), " machines), each done whole in one tick:" }, true)
  -- Each game read on its own, per machine, over up to 2,000 machines of the surface (the
  -- crafts read cost about 17 µs in the user's save, Dec 9, 2026, far above its known reads).
  local es = {}
  for _, unit in ipairs(model.surface_list(db, surface)) do
    local m = db.machines[unit]
    if m and m.e and m.e.valid then es[#es + 1] = m.e end
    if #es >= 2000 then break end
  end
  local recipes = {}
  for i, e in ipairs(es) do recipes[i] = { e.get_recipe() } end
  local READS = {
    { "valid", function(e) return e.valid end },
    { "status", function(e) return e.status end },
    { "get_recipe()", function(e) return e.get_recipe() end },
    { "recipe.name", function(e, r) return r[1] and r[1].name end },
    { "quality.name", function(e, r) return r[2] and r[2].name end },
    { "products_finished", function(e) return e.products_finished end },
    { "crafting_speed", function(e) return e.crafting_speed end },
    { "productivity_bonus", function(e) return e.productivity_bonus end },
    { "force", function(e) return e.force end },
    { "force.index", function(e) return e.force.index end },
    { "type", function(e) return e.type end },
    { "an empty call (the loop's own cost)", function() end },
  }
  local line = { "", "Reads per machine over ", tostring(#es), " machines:" }
  for _, r in ipairs(READS) do
    local fn = r[2]
    local p = helpers.create_profiler()
    for i, e in ipairs(es) do fn(e, recipes[i]) end
    p.stop()
    p.divide(math.max(1, #es))
    line[#line + 1] = { "", "\n  ", r[1], ": ", p }
  end
  put(line, true)
  local all_true = function() return true end
  for _, sort in ipairs({ "starved", "machine" }) do
    runs("  Machines list, no filter, sort " .. sort, function()
      local job = views.new_job({ surface = surface, minutes = 60, sort = sort, descending = true })
      repeat until views.step(db, job, now, all_true)
      return views.finish(job)
    end)
  end
  runs("  Machines list, one step (" .. views.STEP .. " machines, the most a tick does)", function()
    local job = views.new_job({ surface = surface, minutes = 60, sort = "starved", descending = true })
    views.step(db, job, now, all_true)
  end)
  runs("  Items lists, one step (" .. views.STEP .. " machines), iron-plate", function()
    local job = views.new_items_job({ surface = surface, minutes = 60, item = { type = "item", name = "iron-plate", quality = "normal" } })
    views.step_items(db, job, now, collect.recipe_io)
  end)
  runs("  Machines list, state now starved", function()
    local job = views.new_job({ surface = surface, minutes = 60, now_state = 2, sort = "starved", descending = true })
    repeat until views.step(db, job, now, all_true)
    return views.finish(job)
  end)
  for _, name in ipairs({ "iron-plate", "copper-cable" }) do
    local item = { type = "item", name = name, quality = "normal" }
    runs("  Items lists, " .. name, function()
      local job = views.new_items_job({ surface = surface, minutes = 60, item = item })
      repeat until views.step_items(db, job, now, collect.recipe_io)
      return views.finish_items(job)
    end)
    local nets = runs("  Logistics read, " .. name .. ", chests found again", function() return gui.read_logistics(player.force, surface, item, nil) end)
    local cache = {}
    gui.read_logistics(player.force, surface, item, nil, cache, now)
    runs("  Logistics read, " .. name .. ", " .. #cache.chests .. " requesting chests cached (each 5 s refresh)", function()
      return gui.read_logistics(player.force, surface, item, nil, cache, now)
    end)
    local requesters = 0
    for _, net in pairs(player.force.logistic_networks[player.surface.name] or {}) do requesters = requesters + #net.requesters end
    put({ "", "    ", tostring(nets and #nets or 0), " networks listed; ", tostring(requesters), " requester points on the surface" }, true)
  end
  if player.gui.screen.fs_window then
    runs("  Window drawn again (render)", function() gui.render(player) end)
  end
  local ok, size = pcall(function() return #serpent.dump(db) end)
  put({ "", "storage.stats: about ", ok and string.format("%.0f KB", size / 1024) or "?", " serialized" }, true)
end

local function data_text(minutes)
  local db = collect.db()
  local extra = {}
  local ok, size = pcall(function() return #serpent.dump(db) end)
  extra[#extra + 1] = "storage.stats: about " .. (ok and string.format("%.0f KB", size / 1024) or "?") .. " serialized."
  local text = report.text(db, game.tick, minutes, where, extra)
  return text
end

commands.add_command("fstats-data", "Development, read-only: writes the data layer's figures to script-output/" .. FILE .. ". /fstats-data [minutes] (default 60) | measure | perf [minutes] (reads up to 40 machines every tick, default 10 min, to factory-stats-perf.txt)", function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  local arg = cmd.parameter and cmd.parameter:match("^%s*(.-)%s*$") or ""
  local perf_min = arg:match("^perf%s*(%d*)$")
  if perf_min then
    if player then perfcheck.start(player, tonumber(perf_min)) end
    return
  end
  if arg == "measure" then
    timing = { left = 600, ticks = 0, player = cmd.player_index,
      data = helpers.create_profiler(true), gui = helpers.create_profiler(true),
      open = player and player.gui.screen.fs_window ~= nil }
    collect.prof = { schedule = helpers.create_profiler(true), samples = helpers.create_profiler(true), crafts = helpers.create_profiler(true) }
    if player then player.print("Factory Stats: timing the data layer" .. (timing.open and " and the open window" or "") .. " for 10 s.") end
    return
  end
  helpers.write_file(FILE, data_text(tonumber(arg) or 60))
  if player then player.print("Factory Stats: data written to script-output/" .. FILE .. ".") end
end)

probe.register()
stress.register(kit)
kit.register()
scenes.register(kit)

-- Hooks for control.lua. The release stub has none of them.
return {
  -- Runs fn(e) (kind "data": the data layer's tick, "gui": the window's), timed while
  -- /fstats-data measure runs. The data layer's tick ends the run.
  timed = function(kind, fn, e)
    if not timing then return fn(e) end
    local p = timing[kind]
    p.restart()
    fn(e)
    p.stop()
    if kind ~= "data" then return end
    timing.ticks = timing.ticks + 1
    timing.left = timing.left - 1
    if timing.left <= 0 then
      local t = timing
      timing = nil
      t.data.divide(t.ticks)
      t.gui.divide(t.ticks)
      local db = collect.db()
      local player = game.get_player(t.player)
      put({ "", "Factory Stats, tick ", tostring(game.tick), ": ", tostring(#db.list), " machines; samples per tick at most ",
        tostring(collect.cap()), "; ", tostring(t.ticks), " ticks timed" })
      local P = collect.prof
      collect.prof = nil
      for _, p in pairs(P) do p.divide(t.ticks) end
      put({ "", "Data layer, average a tick: ", t.data }, true)
      put({ "", "  of which scheduling: ", P.schedule, "; status samples: ", P.samples, "; crafts reads: ", P.crafts }, true)
      put({ "", "Window, average a tick: ", t.gui, t.open and " (window open from the start)" or " (window closed at the start)" }, true)
      if player then
        single_runs(player)
        player.print("Factory Stats: measured, script-output/" .. MEASURE_FILE .. ".")
      end
    end
  end,
  on_tick = function(e)
    probe.on_tick(e)
    scenes.on_tick(e)
    perfcheck.on_tick(e)
  end,
  on_gui_click = probe.on_gui_click,
  on_gui_opened = probe.on_gui_opened,
}
