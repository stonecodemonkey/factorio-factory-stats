-- The game side of the data layer (spec section 7). It turns the game into model calls:
-- the machine list from one scan per surface and then build and destroy events; one status
-- and recipe read per machine every 5 s; one products_finished read per machine a minute.
-- All data is in storage.stats. Nothing here changes the world.
local model = require("stats/model")
local ring = require("stats/ring")

local M = {}

M.TYPES = { "assembling-machine", "furnace", "rocket-silo" }
M.BUILD_FILTER = {
  { filter = "type", type = "assembling-machine" },
  { filter = "type", type = "furnace" },
  { filter = "type", type = "rocket-silo" },
}
local IS_MACHINE = { ["assembling-machine"] = true, furnace = true, ["rocket-silo"] = true }
local SETTING = "factory-stats-samples-per-tick"

-- defines.entity_status value to state, built once per load from the names.
local state_by_status

local function states()
  if not state_by_status then
    state_by_status = {}
    for name, value in pairs(defines.entity_status) do state_by_status[value] = model.state_of(name) end
  end
  return state_by_status
end

local function nm(x)
  if x == nil then return "normal" end
  if type(x) == "string" then return x end
  return x.name
end

-- The machine's recipe, its quality's name, and its prototype-or-recipe (for energy).
-- An idle furnace's comes from previous_recipe (spec section 4a).
function M.recipe_of(e)
  local r, q = e.get_recipe()
  if r then return r.name, nm(q), r end
  if e.type == "furnace" then
    local p = e.previous_recipe
    if p then
      local name = nm(p.name)
      return name, nm(p.quality), prototypes.recipe[name]
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- The machine list
---------------------------------------------------------------------------

-- The format of storage.stats: 2 leaves recyclers out (Dec 12, 2026); on_tick drops them from
-- an older save once.
M.DB_VERSION = 2

function M.db()
  local db = storage.stats
  if not db then
    db = model.new(game.tick)
    db.version = M.DB_VERSION
    db.ring_version = ring.VERSION
    db.scan = {}
    storage.stats = db
  end
  return db
end

-- Queues every surface for a scan; already known machines are kept as they are.
function M.scan_all()
  local db = M.db()
  db.scan = {}
  for _, surface in pairs(game.surfaces) do db.scan[#db.scan + 1] = surface.index end
end

-- Recyclers are left out (the user's decision, Dec 12, 2026): they make nothing new, their
-- recipe changes with every item they take so their figures keep starting afresh, and their
-- farms (Fulgora, upcycling loops) crowd the lists. A machine counts as a recycler when every
-- crafting category it has is a recycling one. Cached outside storage: prototypes don't change
-- in a running game.
local recycler_cache = {}
local function is_recycler(name)
  local r = recycler_cache[name]
  if r == nil then
    local proto = prototypes.entity[name]
    local cats = proto and proto.crafting_categories
    r = false
    if cats and next(cats) then
      r = true
      for cat in pairs(cats) do
        if not cat:find("^recycling") then r = false break end
      end
    end
    recycler_cache[name] = r
  end
  return r
end
M.is_recycler = is_recycler

function M.add(e)
  if not (e and e.valid and IS_MACHINE[e.type] and e.unit_number) then return end
  if is_recycler(e.name) then return end
  local db = M.db()
  local added = model.add(db, {
    unit = e.unit_number, force = e.force.index, surface = e.surface.index, name = e.name, e = e,
  }, game.tick)
  if added then script.register_on_object_destroyed(e) end
end

local function scan_step(db)
  local index = table.remove(db.scan)
  local surface = index and game.surfaces[index]
  if not surface then return end
  for _, e in pairs(surface.find_entities_filtered({ type = M.TYPES })) do M.add(e) end
end

function M.on_built(ev)
  M.add(ev.entity or ev.destination)
end

function M.on_destroyed(ev)
  if ev.type == defines.target_type.entity and ev.useful_id then
    model.remove(M.db(), ev.useful_id)
  end
end

---------------------------------------------------------------------------
-- Reads
---------------------------------------------------------------------------

local cap_cache
function M.cap()
  if not cap_cache then
    local s = settings.global[SETTING]
    cap_cache = s and s.value or 20
  end
  return cap_cache
end

function M.on_setting_changed(ev)
  if ev.setting == SETTING then cap_cache = nil end
end

-- A reused buffer for the units due this tick (outside storage: filled afresh every tick).
local due, due_crafts = {}, {}
local OTHER = model.OTHER
local sample_m = model.sample_m

-- Development only: profilers for the parts of the tick, set by /fstats-data measure.
M.prof = nil

-- Caches outside storage, rebuilt on demand: they hold only what the game would return anyway,
-- so every client computes the same values. Recipe prototypes don't change in a running game;
-- research bonuses change only when research finishes or is undone (M.forget_research).
local proto_cache = {}     -- recipe name -> { energy, max_prod }
local research_cache = {}  -- force index -> recipe name -> productivity bonus

local function recipe_data(name)
  local c = proto_cache[name]
  if not c then
    local p = prototypes.recipe[name]
    c = { energy = p and p.energy or 0, max_prod = p and p.maximum_productivity }
    proto_cache[name] = c
  end
  return c
end

-- By the machine's stored force index: reading e.force made a new object every read.
local function research_bonus(force_index, name)
  local f = research_cache[force_index]
  if not f then
    f = {}
    research_cache[force_index] = f
  end
  local b = f[name]
  if b == nil then
    local force = game.forces[force_index]
    local r = force and force.recipes[name]
    b = r and r.productivity_bonus or 0
    f[name] = b
  end
  return b
end

-- "name@quality" made once per pair, outside storage (a new string every read fed the
-- garbage collector, whose work the allocating code pays for).
local keys = {}
local function recipe_key(name, quality)
  local q = keys[name]
  if not q then
    q = {}
    keys[name] = q
  end
  local k = q[quality]
  if not k then
    k = name .. "@" .. quality
    q[quality] = k
  end
  return k
end

-- recipe name -> { ["item/name"] = { used, made, ignored } } for the Items tab (views.step_items).
local io_cache = {}   -- outside storage, like proto_cache
local function product_amount(p)
  -- 2.1: a product comes out with its independent probability, times its slice of a shared
  -- roll (uranium processing's U-235 is min 0, max 0.007), plus extra_count_fraction.
  local amount = p.amount or ((p.amount_min or 0) + (p.amount_max or 0)) / 2
  local chance = p.independent_probability or p.probability or 1
  local shared = p.shared_probability
  if type(shared) == "table" and shared.max then chance = chance * (shared.max - (shared.min or 0)) end
  return amount * chance + (p.extra_count_fraction or 0)
end
function M.recipe_io(recipe)
  local io = io_cache[recipe]
  if not io then
    io = {}
    local p = prototypes.recipe[recipe]
    if p then
      for _, ing in pairs(p.ingredients) do
        local k = ing.type .. "/" .. ing.name
        io[k] = io[k] or {}
        io[k].used = (io[k].used or 0) + ing.amount
      end
      for _, prod in pairs(p.products) do
        if prod.type == "item" or prod.type == "fluid" then
          local k = prod.type .. "/" .. prod.name
          io[k] = io[k] or {}
          io[k].made = (io[k].made or 0) + product_amount(prod)
          io[k].ignored = (io[k].ignored or 0) + (prod.ignored_by_productivity or 0)
        end
      end
    end
    io_cache[recipe] = io
  end
  return io
end

function M.forget_research()
  research_cache = {}
end

-- The total productivity: the entity's (modules, beacons, the machine's own bonus) plus the
-- recipe's research bonus, which the entity's doesn't include (spec section 4a), capped at the
-- recipe's maximum.
local function productivity(e, m, name, data)
  local prod = (e.productivity_bonus or 0) + research_bonus(m.force, name)
  if data.max_prod and prod > data.max_prod then prod = data.max_prod end
  return prod
end

local function read_crafts(db, unit, tick)
  local m = db.machines[unit]
  local e = m and m.e
  if not (e and e.valid) then
    if m then model.remove(db, unit) end
    return
  end
  local name, quality = M.recipe_of(e)
  if not name then
    model.crafts(db, unit, tick, false)
    return
  end
  local data = recipe_data(name)
  model.crafts(db, unit, tick, recipe_key(name, quality), e.products_finished, e.crafting_speed,
    productivity(e, m, name, data), data.energy)
end

function M.on_tick(ev)
  local db = storage.stats
  if not db then
    -- A save that had the mod before the data layer existed: on_init and
    -- on_configuration_changed may not run, so start here.
    M.db()
    M.scan_all()
    return
  end
  if db.ring_version ~= ring.VERSION then
    -- Older rings, converted once, in one tick: version 1 packed 7 bits a state (before
    -- Dec 9, 2026); versions 1 and 2 had no running totals.
    local from = db.ring_version or 1
    for _, m in pairs(db.machines) do
      if m.h then
        if from < 2 then ring.upgrade_v1(m.h) end
        if from < 3 then ring.upgrade_sums(m.h) end
      end
    end
    db.ring_version = ring.VERSION
  end
  if not db.by_surface then model.ensure_surface_lists(db) end
  if (db.version or 1) < 2 then
    local gone = {}
    for unit, m in pairs(db.machines) do
      if is_recycler(m.name) then gone[#gone + 1] = unit end
    end
    for _, unit in ipairs(gone) do model.remove(db, unit) end
    db.version = M.DB_VERSION
  end
  if db.scan[1] then scan_step(db) end
  local tick = ev.tick
  local st = states()
  local P = M.prof
  if P then P.schedule.restart() end
  local units, n = model.due_samples(db, M.cap(), due)
  if P then
    P.schedule.stop()
    P.samples.restart()
  end
  -- Status only: the recipe is read once a minute with the crafts (model.sample).
  local machines = db.machines
  for i = 1, n do
    local m = machines[units[i]]
    if m then
      local e = m.e
      if e.valid then
        sample_m(m, tick, st[e.status] or OTHER)
      else
        model.remove(db, units[i])
      end
    end
  end
  if P then
    P.samples.stop()
    P.crafts.restart()
  end
  local cunits, cn = model.due_crafts(db, due_crafts)
  for i = 1, cn do read_crafts(db, cunits[i], tick) end
  if P then P.crafts.stop() end
end

return M
