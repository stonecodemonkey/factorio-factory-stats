-- Milestone 1 scenes (development only; spec section 10): machines with known answers, built
-- by command in a TEST save. Unlike the probe, this builds, powers and stocks entities and
-- changes the force (recipes enabled, a steel productivity research bonus), so never run it
-- in a real save.
--
--   /fstats-scenes          builds the scenes beside the player and starts feeding them
--   /fstats-scenes report   writes each scene's figures beside its expected values
--   /fstats-scenes trace    logs every change of the fed machines' status for 20 s
--   /fstats-scenes clear    removes them
--
-- Fed machines get a fixed number of crafts' worth of ingredients every 10 s, and their output
-- is emptied every tick, so their working share and crafts per minute are known in advance.
local collect = require("stats/collect")
local model = require("stats/model")
local report = require("stats/report")
local views = require("stats/views")
local gui = require("gui")

local M = {}

local FILE = "factory-stats-scenes.txt"
local CYCLE = 600   -- ticks between feeds (10 s)
local STEEL_RESEARCH = 0.5

-- name, machine, recipe, feed per cycle, modules, powered, expected
-- Expected shares are of the samples not down; crafts are normal crafts.
local SCENES = {
  { label = "starved", machine = "assembling-machine-3", recipe = "iron-gear-wheel",
    expect = "working 0%, starved 100%" },
  { label = "blocked", machine = "assembling-machine-3", recipe = "iron-gear-wheel",
    input = { "iron-plate", 100 }, output = { "iron-gear-wheel", 100 },
    expect = "working 0%, blocked 100%" },
  -- 0.5 s gears at speed 1.25: 24 ticks a craft; 12 crafts every 600 ticks.
  { label = "fed 48%", machine = "assembling-machine-3", recipe = "iron-gear-wheel",
    feed = { "iron-plate", 24 },
    expect = "working 48%, starved 52%, 72 crafts/min, performance 100%" },
  -- Four productivity module 3s: speed 1.25 x 0.4 = 0.5, 60 ticks a craft, +40%.
  { label = "productivity +40%", machine = "assembling-machine-3", recipe = "iron-gear-wheel",
    feed = { "iron-plate", 12 }, modules = { "productivity-module-3", 4 },
    expect = "working 60%, starved 40%, 36 crafts/min (products_finished +50.4/min), performance 100%" },
  -- Steel: 16 s at speed 2 = 480 ticks; one craft every 600 ticks; research bonus +50%.
  { label = "steel, research +50%", machine = "electric-furnace", recipe = "steel-plate",
    feed = { "iron-plate", 5 },
    expect = "working 80%, starved 20%, 6 crafts/min (products_finished +9/min), performance 100%" },
  { label = "fluid starved", machine = "chemical-plant", recipe = "plastic-bar",
    input = { "coal", 10 },
    expect = "working 0%, starved 100%" },
  { label = "unpowered", machine = "assembling-machine-3", recipe = "iron-gear-wheel",
    input = { "iron-plate", 100 }, unpowered = true,
    expect = "availability 0% (down 100%)" },
  { label = "no recipe", machine = "assembling-machine-3",
    expect = "availability 0% (down 100%)" },
}

local function inventory(e, which)
  return e.get_inventory(defines.inventory[which])
end

local function clear(player)
  local st = storage.fs_scenes
  if st then
    for _, e in pairs(st.entities) do if e.valid then e.destroy({ raise_destroy = true }) end end
  end
  storage.fs_scenes = nil
end

local function build(player)
  clear(player)
  local surface = player.surface
  local force = player.force
  for _, name in ipairs({ "iron-gear-wheel", "steel-plate", "plastic-bar" }) do force.recipes[name].enabled = true end
  force.recipes["steel-plate"].productivity_bonus = STEEL_RESEARCH

  local x0 = math.floor(player.position.x) + 6
  local y0 = math.floor(player.position.y) - 4
  local area = { { x0 - 2, y0 - 12 }, { x0 + 6 * #SCENES + 30, y0 + 8 } }
  for _, e in pairs(surface.find_entities_filtered({ area = area })) do
    if e.valid and e.type ~= "character" then e.destroy() end
  end
  local tiles = {}
  for x = area[1][1], area[2][1] do
    for y = area[1][2], area[2][2] do tiles[#tiles + 1] = { name = "refined-concrete", position = { x, y } } end
  end
  surface.set_tiles(tiles)

  local entities, machines = {}, {}
  local function make(spec)
    spec.force = force
    spec.raise_built = true
    local e = surface.create_entity(spec)
    entities[#entities + 1] = e
    return e
  end

  -- Power: an interface and a line of substations, wired explicitly.
  local iface = make({ name = "electric-energy-interface", position = { x0, y0 - 3 } })
  iface.electric_buffer_size = 1e10
  iface.power_production = 1e9
  local prev
  for x = x0, x0 + 6 * #SCENES, 12 do
    local pole = make({ name = "substation", position = { x + 1, y0 - 3 } })
    if prev then
      prev.get_wire_connector(defines.wire_connector_id.pole_copper, true)
        .connect_to(pole.get_wire_connector(defines.wire_connector_id.pole_copper, true))
    end
    prev = pole
  end

  for i, sc in ipairs(SCENES) do
    -- The unpowered scene stands well away from the substations.
    local x = sc.unpowered and (x0 + 6 * #SCENES + 24) or (x0 + (i - 1) * 6 + 1)
    local e = make({ name = sc.machine, position = { x + 0.5, y0 + 2.5 } })
    if sc.recipe and e.type ~= "furnace" then e.set_recipe(sc.recipe) end
    if sc.modules then inventory(e, "crafter_modules").insert({ name = sc.modules[1], count = sc.modules[2] }) end
    if sc.input then inventory(e, "crafter_input").insert({ name = sc.input[1], count = sc.input[2] }) end
    if sc.output then inventory(e, "crafter_output").insert({ name = sc.output[1], count = sc.output[2] }) end
    machines[#machines + 1] = { e = e, scene = sc, unit = e.unit_number }
  end

  -- Logistics (milestone 3): a roboport with no robots, so nothing moves and the numbers hold
  -- still; a storage chest with 500 iron plates; a requester chest asking for 200. The starved
  -- gear machine stands in the network, so its Info's iron plate link puts it first.
  make({ name = "roboport", position = { x0 + 7, y0 - 7 } })
  local storage_chest = make({ name = "storage-chest", position = { x0 + 3.5, y0 - 7.5 } })
  storage_chest.insert({ name = "iron-plate", count = 500 })
  local requester = make({ name = "requester-chest", position = { x0 + 11.5, y0 - 7.5 } })
  local sections = requester.get_logistic_sections()
  local section = sections and (sections.get_section(1) or sections.add_section())
  if section then
    section.set_slot(1, { value = { type = "item", name = "iron-plate", quality = "normal", comparator = "=" }, min = 200 })
  end

  storage.fs_scenes = { entities = entities, machines = machines, next = game.tick + 60, started = game.tick }
  player.print(string.format("Factory Stats scenes: %d machines built. Let them run for 10 minutes, then /fstats-scenes report.", #machines))
end

-- /fstats-scenes trace: every change of a fed machine's status, contents or crafting over
-- two feed cycles, to see which status the game reports at each moment.
local TRACE_FILE = "factory-stats-trace.txt"
local trace = nil
local status_name = nil

local function snapshot(e)
  local inp = inventory(e, "crafter_input")
  local out = inventory(e, "crafter_output")
  return string.format("%s | in %d | out %d | crafting %s | progress %.2f",
    status_name[e.status] or tostring(e.status), inp and inp.get_item_count() or -1, out and out.get_item_count() or -1,
    tostring(e.is_crafting()), e.crafting_progress)
end

local function trace_tick(tick)
  local st = storage.fs_scenes
  for _, m in ipairs(st.machines) do
    if m.scene.feed and m.e.valid then
      local snap = snapshot(m.e)
      if trace.last[m.unit] ~= snap then
        trace.last[m.unit] = snap
        trace.lines[#trace.lines + 1] = string.format("%6d (cycle +%3d)  %-22s %s", tick, (tick - st.next + CYCLE) % CYCLE, m.scene.label, snap)
      end
    end
  end
  if tick >= trace.stop then
    helpers.write_file(TRACE_FILE, table.concat(trace.lines, "\n") .. "\n")
    local player = game.get_player(trace.player)
    if player then player.print("Factory Stats scenes: trace written to script-output/" .. TRACE_FILE .. ".") end
    trace = nil
  end
end

function M.on_tick(ev)
  local st = storage.fs_scenes
  if not st then return end
  -- Fed machines' output is taken away at once, as an output inserter would: an assembler
  -- idle with items in its output reports full_output (the trace, Dec 8, 2026).
  for _, m in ipairs(st.machines) do
    if m.scene.feed and m.e.valid then
      local out = inventory(m.e, "crafter_output")
      if not out.is_empty() then out.clear() end
    end
  end
  if trace then trace_tick(ev.tick) end
  if ev.tick < st.next then return end
  st.next = st.next + CYCLE
  for _, m in ipairs(st.machines) do
    local e, sc = m.e, m.scene
    if e.valid and sc.feed then
      inventory(e, "crafter_output").clear()
      inventory(e, "crafter_input").insert({ name = sc.feed[1], count = sc.feed[2] })
    end
  end
end

local function write_report(player)
  local st = storage.fs_scenes
  if not st then
    player.print("Factory Stats scenes: none built.")
    return
  end
  local db = collect.db()
  local now = game.tick
  local lines = { string.format("Factory Stats scenes, tick %d, running %.1f min. Window: 60 min (since each machine was built).",
    now, (now - st.started) / 3600), "" }
  for _, m in ipairs(st.machines) do
    local rec = db.machines[m.unit]
    lines[#lines + 1] = m.scene.label .. " (" .. m.scene.machine .. ")"
    lines[#lines + 1] = "  expected: " .. m.scene.expect
    if rec then
      local f = model.figures(rec, now, 60)
      lines[#lines + 1] = "  measured: " .. report.line(f)
      lines[#lines + 1] = string.format("            products_finished %.1f/min; productivity used %+d%%; speed %s; recipe %s",
        f.finished * 3600 / math.max(1, (rec.crafts_last or now) - (rec.crafts_since or now)), math.floor((rec.prod or 0) * 100 + 0.5),
        tostring(rec.speed), tostring(rec.recipe))
    else
      lines[#lines + 1] = "  measured: NOT IN THE DATA LAYER"
    end
    lines[#lines + 1] = ""
  end

  -- The Items tab, worked out by the window's own code (milestone 3). On a fresh test save the
  -- scenes are the only machines on the surface.
  lines[#lines + 1] = "== Items tab (" .. player.surface.name .. ", 60 min) =="
  local ITEMS = {
    { { type = "item", name = "iron-plate", quality = "normal" },
      "used 246/min by 6 (fed 144, productivity 72, steel 30; starved, blocked, unpowered 0); made by 0" },
    { { type = "item", name = "iron-gear-wheel", quality = "normal" },
      "used by 0; made 122.4/min by 5 (fed 72, productivity 50.4; starved, blocked, unpowered 0)" },
    { { type = "item", name = "steel-plate", quality = "normal" }, "made 9/min by 1 (research +50%)" },
    { { type = "fluid", name = "petroleum-gas" }, "used 0/min by 1 (fluid starved)" },
  }
  local starved = st.machines[1] and st.machines[1].unit
  for _, it in ipairs(ITEMS) do
    local job = views.new_items_job({ surface = player.surface.index, minutes = 60, item = it[1] })
    repeat until views.step_items(db, job, now, collect.recipe_io)
    local used, made = views.finish_items(job)
    lines[#lines + 1] = it[1].name
    lines[#lines + 1] = "  expected: " .. it[2]
    lines[#lines + 1] = string.format("  measured: used %.1f/min by %d; made %.1f/min by %d", used.rate, used.count, made.rate, made.count)
    for _, side in ipairs({ { "used", used }, { "made", made } }) do
      for _, row in ipairs(side[2].rows) do
        local rec = db.machines[row[1]]
        local label = "?"
        for _, m in ipairs(st.machines) do if m.unit == row[1] then label = m.scene.label end end
        lines[#lines + 1] = string.format("    %s %-22s %.1f/min  (%s)", side[1], label, row[2], rec and tostring(rec.recipe) or "gone")
      end
    end
    local logi = gui.read_logistics(player.force, player.surface.index, it[1], starved)
    if logi then
      for _, r in ipairs(logi) do
        lines[#lines + 1] = string.format("    network #%d%s: available %d, on the way %d, requested %d by %d chests",
          r.id, r.mine and " (the starved machine's)" or "", r.available, r.flight, r.requested, r.chests)
      end
      if #logi == 0 then lines[#lines + 1] = "    no network holds or requests it" end
    end
    lines[#lines + 1] = ""
  end
  lines[#lines + 1] = "expected logistics for iron plates: the starved machine's network first: available 500, on the way 0, requested 200 by 1 chest"
  helpers.write_file(FILE, table.concat(lines, "\n"))
  player.print("Factory Stats scenes: report written to script-output/" .. FILE .. ".")
end

function M.register(kit)
  commands.add_command("fstats-scenes", "Development, TEST SAVES ONLY (builds and changes the force): machines with known answers. /fstats-scenes [report | trace | clear]", function(cmd)
    local player = cmd.player_index and game.get_player(cmd.player_index)
    if not player then return end
    local arg = cmd.parameter and cmd.parameter:match("^%s*(.-)%s*$") or ""
    if arg == "report" then return write_report(player) end
    if arg == "trace" then
      if not storage.fs_scenes then return player.print("Factory Stats scenes: none built.") end
      status_name = {}
      for k, v in pairs(defines.entity_status) do status_name[v] = k end
      trace = { stop = game.tick + 2 * CYCLE, lines = { "tick (ticks since the last feed)  scene  status | input items | output items | is_crafting | crafting_progress" }, last = {}, player = player.index }
      player.print("Factory Stats scenes: tracing the fed machines for 20 s.")
      return
    end
    if arg == "clear" then
      clear(player)
      player.print("Factory Stats scenes: removed.")
      return
    end
    kit.ensure(player)
    build(player)
  end)
end

return M
