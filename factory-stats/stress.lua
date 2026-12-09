-- The stress factory (development only; spec sections 7 and 10): TEST SAVES ONLY. Builds,
-- powers and stocks machines on its own lab surface and enables recipes on the force.
--
--   /fstats-stress [machines]   builds them (default 10,000) on the surface "fstats-stress"
--   /fstats-stress visit        takes you there
--   /fstats-stress clear        deletes the surface
--
-- Machines stand in blocks of 4 x 4 with a 2-tile lane between blocks and a substation at every
-- lane crossing (18 tiles apart, a substation's wire reach). A mix of recipes and stocks gives
-- working, starved, blocked and down machines; the stocks run out, so after a few minutes most
-- are starved or blocked, which costs the same to sample. Beside them, a logistics area: a
-- column of roboports (no robots), a storage chest with iron and copper plates, and 1,000
-- requester chests asking for iron plates (odd) or copper plates (even).
local M = {}

local SURFACE = "fstats-stress"
local BLOCK = 4          -- machines a side per block
local PITCH = 4          -- tiles per machine
local LANE = 2
local PERIOD = BLOCK * PITCH + LANE   -- 18
local REQUESTERS = 1000

local function surface_for(radius_chunks)
  local s = game.surfaces[SURFACE]
  if not s then
    s = game.create_surface(SURFACE, { width = 0, height = 0, peaceful_mode = true })
    s.generate_with_lab_tiles = true
    s.always_day = true
  end
  s.request_to_generate_chunks({ 0, 0 }, radius_chunks)
  s.force_generate_chunk_requests()
  return s
end

local function connect(a, b)
  local ok = pcall(function()
    a.get_wire_connector(defines.wire_connector_id.pole_copper, true)
      .connect_to(b.get_wire_connector(defines.wire_connector_id.pole_copper, true))
  end)
  return ok
end

-- What machine i gets: a recipe and its input stock.
local function mix(i)
  local r = i % 10
  if r == 0 then return nil end                                        -- down: no recipe
  if r <= 3 then return "iron-gear-wheel" end                          -- starved
  if r <= 6 then return "iron-gear-wheel", { { "iron-plate", 10 * (i % 7 + 1) } } end
  if r <= 8 then return "copper-cable", { { "copper-plate", 20 * (i % 5 + 1) } } end
  return "electronic-circuit", { { "iron-plate", 20 }, { "copper-cable", 60 } }
end

local function build(player, n)
  local force = player.force
  for _, name in ipairs({ "iron-gear-wheel", "copper-cable", "electronic-circuit" }) do force.recipes[name].enabled = true end
  local blocks = math.ceil(math.sqrt(n / (BLOCK * BLOCK)))
  local width = blocks * PERIOD
  local x0, y0 = -math.floor(width / 2), -math.floor(width / 2)
  local surface = surface_for(math.ceil((width / 2 + 120) / 32) + 1)
  for _, e in pairs(surface.find_entities_filtered({ force = force })) do e.destroy() end

  local function make(spec)
    spec.force = force
    return surface.create_entity(spec)
  end

  -- Power: an interface and a substation at every lane crossing, wired right and down.
  local iface = make({ name = "electric-energy-interface", position = { x0 - 4, y0 - 4 } })
  iface.electric_buffer_size = 1e11
  iface.power_production = 1e10
  local poles, failed = {}, 0
  for by = 0, blocks do
    poles[by] = {}
    for bx = 0, blocks do
      local p = make({ name = "substation", position = { x0 + bx * PERIOD - 1, y0 + by * PERIOD - 1 } })
      poles[by][bx] = p
      if bx > 0 and not connect(poles[by][bx - 1], p) then failed = failed + 1 end
      if by > 0 and not connect(poles[by - 1][bx], p) then failed = failed + 1 end
    end
  end

  -- Machines; raise_built lets the data layer add them as a player's build would.
  local built, i = 0, 0
  for by = 0, blocks - 1 do
    for bx = 0, blocks - 1 do
      for my = 0, BLOCK - 1 do
        for mx = 0, BLOCK - 1 do
          if built < n then
            i = i + 1
            local x = x0 + bx * PERIOD + mx * PITCH + 1.5
            local y = y0 + by * PERIOD + my * PITCH + 1.5
            local e = make({ name = "assembling-machine-3", position = { x, y }, raise_built = true })
            if e then
              built = built + 1
              local recipe, stock = mix(i)
              if recipe then
                e.set_recipe(recipe)
                local inv = e.get_inventory(defines.inventory.crafter_input)
                for _, s in ipairs(stock or {}) do inv.insert({ name = s[1], count = s[2] }) end
              end
            end
          end
        end
      end
    end
  end

  -- Logistics, east of the machines: roboports every 48 tiles in a column with their own
  -- power, a storage chest, and the requester chests in rows within the roboports' reach.
  local lx = x0 + width + 30
  local iface2 = make({ name = "electric-energy-interface", position = { lx - 8, y0 - 4 } })
  iface2.electric_buffer_size = 1e10
  iface2.power_production = 1e9
  local prev
  for y = y0, y0 + width, 18 do
    local pole = make({ name = "substation", position = { lx - 8, y } })
    if prev and not connect(prev, pole) then failed = failed + 1 end
    prev = pole
  end
  for y = y0, y0 + width, 48 do make({ name = "roboport", position = { lx, y } }) end
  local store = make({ name = "storage-chest", position = { lx - 3.5, y0 - 4.5 } })
  store.insert({ name = "iron-plate", count = 4000 })
  store.insert({ name = "copper-plate", count = 4000 })
  local placed = 0
  for k = 0, REQUESTERS - 1 do
    local x = lx + 3 + (k % 20)
    local y = y0 + math.floor(k / 20) * 2
    local chest = make({ name = "requester-chest", position = { x + 0.5, y + 0.5 } })
    if chest then
      placed = placed + 1
      local sections = chest.get_logistic_sections()
      local section = sections and (sections.get_section(1) or sections.add_section())
      if section then
        local item = k % 2 == 1 and "iron-plate" or "copper-plate"
        section.set_slot(1, { value = { type = "item", name = item, quality = "normal", comparator = "=" }, min = k % 2 == 1 and 200 or 100 })
      end
    end
  end
  player.print(string.format("Factory Stats stress: %d machines, %d substations (%d wires failed), %d requester chests on surface %s. /fstats-stress visit to look; /fstats-data measure there.",
    built, (blocks + 1) * (blocks + 1), failed, placed, SURFACE))
end

function M.register(kit)
  commands.add_command("fstats-stress", "Development, TEST SAVES ONLY (builds on its own surface and enables recipes): /fstats-stress [machines] | visit | clear", function(cmd)
    local player = cmd.player_index and game.get_player(cmd.player_index)
    if not player then return end
    local arg = cmd.parameter and cmd.parameter:match("^%s*(.-)%s*$") or ""
    if arg == "clear" then
      if game.surfaces[SURFACE] then game.delete_surface(SURFACE) end
      player.print("Factory Stats stress: surface deleted.")
      return
    end
    kit.ensure(player)
    if arg == "visit" then
      local s = game.surfaces[SURFACE]
      if not s then return player.print("Factory Stats stress: not built.") end
      player.teleport(s.find_non_colliding_position("character", { 0, 0 }, 40, 0.5) or { 0, 0 }, s)
      kit.test_surface(player, s)
      return
    end
    build(player, math.max(16, math.min(tonumber(arg) or 10000, 40000)))
  end)
end

return M
