-- Milestone 1 scenes (development only; spec section 10): machines with known answers, built
-- by command in a TEST save. Unlike the probe, this builds, powers and stocks entities and
-- changes the force (recipes enabled, a steel productivity research bonus), so never run it
-- in a real save.
--
--   /fstats-scenes          builds the scenes beside the player and starts feeding them
--   /fstats-scenes report   writes each scene's figures beside its expected values
--   /fstats-scenes clear    removes them
--
-- Fed machines get a fixed number of crafts' worth of ingredients every 10 s, and their output
-- is emptied then, so their working share and crafts per minute are known in advance.
local collect = require("stats/collect")
local model = require("stats/model")
local report = require("stats/report")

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
  local area = { { x0 - 2, y0 - 4 }, { x0 + 6 * #SCENES + 30, y0 + 8 } }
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

  storage.fs_scenes = { entities = entities, machines = machines, next = game.tick + 60, started = game.tick }
  player.print(string.format("Factory Stats scenes: %d machines built. Let them run for 10 minutes, then /fstats-scenes report.", #machines))
end

function M.on_tick(ev)
  local st = storage.fs_scenes
  if not (st and ev.tick >= st.next) then return end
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
        f.finished * 3600 / math.max(1, now - (rec.crafts_since or now)), math.floor((rec.prod or 0) * 100 + 0.5),
        tostring(rec.speed), tostring(rec.recipe))
    else
      lines[#lines + 1] = "  measured: NOT IN THE DATA LAYER"
    end
    lines[#lines + 1] = ""
  end
  helpers.write_file(FILE, table.concat(lines, "\n"))
  player.print("Factory Stats scenes: report written to script-output/" .. FILE .. ".")
end

function M.register(kit)
  commands.add_command("fstats-scenes", "Development, TEST SAVES ONLY (builds and changes the force): machines with known answers. /fstats-scenes [report | clear]", function(cmd)
    local player = cmd.player_index and game.get_player(cmd.player_index)
    if not player then return end
    local arg = cmd.parameter and cmd.parameter:match("^%s*(.-)%s*$") or ""
    if arg == "report" then return write_report(player) end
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
