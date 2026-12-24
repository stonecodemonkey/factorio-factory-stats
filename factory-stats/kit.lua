-- The test kit (development only). Every test command gives it once per player per save;
-- /fstats-kit gives it again. Adapted from Railnet Health's kit.
local M = {}

local QUALITY = "legendary"

-- Fills the mech armor's 10 x 12 grid: 32 + 32 + 16 + 16 of 120 cells.
local EQUIPMENT = {
  { "fusion-reactor-equipment", 2 },
  { "exoskeleton-equipment", 4 },
  { "personal-roboport-mk2-equipment", 4 },
  { "battery-mk3-equipment", 8, "battery-mk2-equipment" },
}

-- Robots and radars are legendary; everything else built stays normal quality, like a player's factory.
local ITEMS = {
  { "construction-robot", 100, QUALITY },
  { "electric-energy-interface", 5 },
  { "substation", 50 },
  { "assembling-machine-3", 20 },
  { "chemical-plant", 10 },
  { "electric-furnace", 20 },
  { "foundry", 5 },
  { "bulk-inserter", 50 },
  { "steel-chest", 50 },
  { "infinity-chest", 10 },
  { "productivity-module-3", 20 },
  { "speed-module-3", 20 },
  { "constant-combinator", 10 },
  { "blueprint", 1 },
  { "deconstruction-planner", 1 },
}

-- The base game without Space Age has no mech armor, no battery MK3 and no foundry, and
-- without the Quality mod no legendary: fall back to what exists, skip the rest.
local function exists(name) return prototypes.item[name] ~= nil end

function M.give(player)
  local q = prototypes.quality[QUALITY] and QUALITY or "normal"
  local armor_name = exists("mech-armor") and "mech-armor" or "power-armor-mk2"
  if not player.character then
    player.print("Factory Stats kit: you need a character. Leave remote view or the map editor first.")
    return false
  end

  -- Wear the armor if the armor slot is free; otherwise it goes in the main inventory.
  local armor_inv = player.get_inventory(defines.inventory.character_armor)
  local main = player.get_inventory(defines.inventory.character_main)
  local armor, worn = nil, false
  if armor_inv and armor_inv.is_empty() then
    armor_inv.insert({ name = armor_name, quality = q })
    armor, worn = armor_inv[1], true
  elseif main.insert({ name = armor_name, quality = q }) > 0 then
    armor = main.find_item_stack({ name = armor_name, quality = q })
  end
  local placed, wanted = 0, 0
  if armor and armor.valid_for_read then
    local grid = armor.grid or armor.create_grid()
    for _, eq in ipairs(EQUIPMENT) do
      local name = prototypes.equipment[eq[1]] and eq[1] or eq[3]
      for _ = 1, name and eq[2] or 0 do
        wanted = wanted + 1
        if grid.put({ name = name, quality = q }) then placed = placed + 1 end
      end
    end
  end

  local missing = {}
  for _, it in ipairs(ITEMS) do
    if exists(it[1]) then
      local got = player.insert({ name = it[1], count = it[2], quality = it[3] and q or "normal" })
      if got < it[2] then missing[#missing + 1] = it[1] .. " x" .. (it[2] - got) end
    end
  end

  -- Very fast robots for test saves (+5000% speed, with the battery to match). Only ever raised.
  local force = player.force
  force.worker_robots_speed_modifier = math.max(force.worker_robots_speed_modifier, 50)
  force.worker_robots_battery_modifier = math.max(force.worker_robots_battery_modifier, 50)

  storage.kitted = storage.kitted or {}
  storage.kitted[player.index] = true
  player.print(string.format("Factory Stats kit: %s %s%s (%d of %d %s equipment fitted), 100 %s construction robots (51x faster), and building supplies.",
    q, armor_name, worn and ", worn" or " in your inventory", placed, wanted, q, q))
  if #missing > 0 then player.print("Factory Stats kit: no room for " .. table.concat(missing, ", ")) end
  return true
end

-- Always daylight for clear screenshots, peaceful biters, and the map charted around the player.
-- Also call it for any other surface a test builds on.
local CHART_RADIUS = 400
function M.test_surface(player, surface)
  surface = surface or player.surface
  surface.always_day = true
  -- Biters leave tests alone: peaceful (they only fight back) and a cease-fire both ways.
  surface.peaceful_mode = true
  pcall(function()
    local enemy = game.forces.enemy
    enemy.set_cease_fire(player.force, true)
    player.force.set_cease_fire(enemy, true)
  end)
  local p = player.position
  player.force.chart(surface, { { p.x - CHART_RADIUS, p.y - CHART_RADIUS }, { p.x + CHART_RADIUS, p.y + CHART_RADIUS } })
end

-- For test commands: the kit once per player per save; daylight and a charted map every time.
function M.ensure(player)
  if not (storage.kitted and storage.kitted[player.index]) then M.give(player) end
  M.test_surface(player)
end

function M.register()
  commands.add_command("fstats-kit", "Development: gives you the test kit (legendary mech armor with equipment, robots, machines and building supplies).", function(cmd)
    local player = cmd.player_index and game.get_player(cmd.player_index)
    if player and M.give(player) then M.test_surface(player) end
  end)
end

return M
