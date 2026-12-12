-- The data layer's model: machines, their samples and their figures (spec sections 5 and 7).
-- Pure Lua: collect.lua turns the game into calls here, and the tests drive it directly.
--
-- db = {
--   machines = { [unit] = machine },  list = { unit, ... },  pos = { [unit] = index in list },
--   by_surface = { [surface index] = { list = { unit, ... }, pos = { [unit] = index } } }: the
--     window's jobs walk only the surface's machines (in the user's save, Dec 9, 2026, a job on
--     a surface of 2,653 machines walked all 7,095),
--   round = the sampling round (see due_samples),  credit, crafts_credit, crafts_next,  seed,
-- }
-- machine = {
--   unit, force, surface, name,          what it is (set by the caller)
--   e,                                   the entity, opaque here (collect.lua's)
--   recipe,                              "name@quality" or false; seen once sampled
--   state, since,                        its state at the last sample, and since when
--   last,                                the tick of its last sample
--   first,                               when its figures start (added, or its recipe changed)
--   pf, crafts_since, crafts_last        products_finished at the last crafts read; the ticks of the first and last
--   speed, prod, energy,                 crafting speed, total productivity, recipe time (s)
--   h,                                   its ring (ring.lua), created at the first sample
-- }
local ring = require("stats/ring")

local M = {}

M.PERIOD = 300          -- ticks between two samples of one machine (5 s)
M.CRAFTS_PERIOD = 3600  -- ticks between two crafts reads of one machine (1 min)
M.MIN_SAMPLES = 30      -- fewer than this: figures are shown greyed (spec section 7)

-- State numbers, in ring order.
M.WORKING, M.STARVED, M.BLOCKED, M.DOWN, M.OTHER = 1, 2, 3, 4, 5
M.STATE_NAMES = { "working", "starved", "blocked", "down", "other" }

-- Status name (defines.entity_status) to state, spec section 5.2. Anything else is Other.
M.STATE_OF = {
  working = 1, normal = 1, low_power = 1,
  item_ingredient_shortage = 2, fluid_ingredient_shortage = 2, no_ingredients = 2,
  no_input_fluid = 2, waiting_for_source_items = 2, missing_required_fluid = 2,
  full_output = 3, full_burnt_result_output = 3, waiting_for_space_in_destination = 3,
  -- A silo preparing or launching its rocket builds no parts: its output is being taken away.
  waiting_to_launch_rocket = 3, preparing_rocket_for_launch = 3, launching_rocket = 3,
  no_power = 4, no_fuel = 4, no_recipe = 4, recipe_not_researched = 4,
  disabled_by_control_behavior = 4, disabled_by_script = 4, marked_for_deconstruction = 4, frozen = 4,
  not_plugged_in_electric_network = 4, recharging_after_power_outage = 4, paused = 4, disabled = 4,
}

function M.state_of(status_name)
  return M.STATE_OF[status_name] or M.OTHER
end

function M.new(tick)
  return {
    machines = {}, list = {}, pos = {}, by_surface = {},
    round = nil, credit = 0,
    crafts_credit = 0, crafts_next = 1,
    seed = 20261208,   -- Park-Miller: any value from 1 to 2^31 - 2
    created = tick,
  }
end

---------------------------------------------------------------------------
-- The machine list
---------------------------------------------------------------------------

-- Adds a machine record (unit, force, surface, name, e). Returns false if already known.
function M.add(db, rec, tick)
  local unit = rec.unit
  if db.machines[unit] then return false end
  rec.first = tick
  rec.since = tick
  db.machines[unit] = rec
  local list = db.list
  list[#list + 1] = unit
  db.pos[unit] = #list
  local s = db.by_surface[rec.surface or 0]
  if not s then
    s = { list = {}, pos = {} }
    db.by_surface[rec.surface or 0] = s
  end
  s.list[#s.list + 1] = unit
  s.pos[unit] = #s.list
  return true
end

-- The units on one surface (a list never to be changed by the caller).
local EMPTY = {}
function M.surface_list(db, surface)
  local s = db.by_surface and db.by_surface[surface]
  return s and s.list or EMPTY
end

-- Builds the per-surface lists for a db from before they existed.
function M.ensure_surface_lists(db)
  if db.by_surface then return false end
  db.by_surface = {}
  for _, unit in ipairs(db.list) do
    local m = db.machines[unit]
    local s = db.by_surface[m.surface or 0]
    if not s then
      s = { list = {}, pos = {} }
      db.by_surface[m.surface or 0] = s
    end
    s.list[#s.list + 1] = unit
    s.pos[unit] = #s.list
  end
  return true
end

local function swap_remove(list, pos, unit)
  local i = pos[unit]
  if not i then return end
  local last = list[#list]
  list[i] = last
  pos[last] = i
  list[#list] = nil
  pos[unit] = nil
end

-- Removes a machine: the last one in the list takes its place.
function M.remove(db, unit)
  if not db.pos[unit] then return false end
  swap_remove(db.list, db.pos, unit)
  local m = db.machines[unit]
  local s = m and db.by_surface and db.by_surface[m.surface or 0]
  if s then swap_remove(s.list, s.pos, unit) end
  db.machines[unit] = nil
  return true
end

---------------------------------------------------------------------------
-- Scheduling
---------------------------------------------------------------------------

-- A small deterministic generator (multiplayer: every client draws the same numbers): Park and
-- Miller's, whose products stay under 2^46, exact in Lua's doubles. A number in [0, n) is taken
-- from the whole value, not its low bits: the first version used a power-of-two LCG's low bits,
-- which repeat with a short period and locked the samples to a 10 s cycle (scenes, Dec 8, 2026).
local function random(db, n)
  db.seed = (db.seed * 16807) % 2147483647
  return math.floor(db.seed / 2147483647 * n)
end

-- A new round visits every machine once, in list order from a random start. A machine is then
-- sampled at a different point of the 5 seconds each round, so a build that runs on a fixed
-- cycle can't stay in step with its samples (spec section 7, "Sampling and aliasing").
-- List order, not a shuffled one: the list is in scan order, so neighbours in it are
-- neighbours in the game's memory. In the user's save (7,095 machines, Dec 8, 2026) a random
-- step cost about 7 µs a machine, against 0.5 µs read in order.
local function new_round(db)
  local n = #db.list
  db.round = { n = n, start = n > 0 and random(db, n) or 0, step = 1, k = 0 }
  -- Shift the round by a random part of one sample's spacing, so that with few machines the
  -- samples don't fall on the same few points of every cycle (found with the scenes, Dec 8, 2026).
  -- The previous round's shift is given back, so the average stays one sample per PERIOD.
  local jitter = random(db, M.PERIOD)
  db.credit = db.credit + (db.jitter or 0) - jitter
  db.jitter = jitter
end

-- The units to sample this tick, and how many. Each machine is sampled once per PERIOD ticks;
-- with more machines than cap * PERIOD, at most cap a tick, and each machine less often. out,
-- if given, is a buffer to fill (entries past the count are stale: use the count).
function M.due_samples(db, cap, out)
  local n = #db.list
  out = out or {}
  local count = 0
  if n == 0 then return out, 0 end
  -- Whole-number credit, in machines x ticks: exact, so no sample is lost to rounding.
  db.credit = db.credit + math.min(n, cap * M.PERIOD)
  local take = db.credit > 0 and math.floor(db.credit / M.PERIOD) or 0   -- credit is negative after a round's shift
  db.credit = db.credit - take * M.PERIOD
  for _ = 1, take do
    local r = db.round
    if not r or r.k >= r.n or r.n == 0 then
      new_round(db)
      r = db.round
      if r.n == 0 then break end
    end
    local i = (r.start + r.k * r.step) % r.n + 1
    r.k = r.k + 1
    -- The list may have shrunk since the round began; a gone index is skipped.
    local unit = db.list[i]
    if unit then
      count = count + 1
      out[count] = unit
    end
  end
  return out, count
end

-- The units whose crafts to read this tick: in list order, each once per CRAFTS_PERIOD.
-- out, if given, is a buffer to fill: use the count returned.
function M.due_crafts(db, out)
  local n = #db.list
  out = out or {}
  local count = 0
  if n == 0 then return out, 0 end
  db.crafts_credit = db.crafts_credit + n
  local take = math.floor(db.crafts_credit / M.CRAFTS_PERIOD)
  db.crafts_credit = db.crafts_credit - take * M.CRAFTS_PERIOD
  for _ = 1, take do
    if db.crafts_next > n then db.crafts_next = 1 end
    count = count + 1
    out[count] = db.list[db.crafts_next]
    db.crafts_next = db.crafts_next + 1
  end
  return out, count
end

---------------------------------------------------------------------------
-- Observations
---------------------------------------------------------------------------

-- Starts the machine's figures afresh (its recipe changed).
local function restart(m, tick)
  m.h = nil
  m.first = tick
  m.pf = nil
  m.crafts_since = nil
  m.crafts_last = nil
  m.last = nil
end

-- One sample: the machine's state (1 to 5) and its recipe key ("name@quality", or false).
-- One sample: the machine's state (1 to 5). Only the status is read per sample; the recipe
-- comes with the crafts read (measured in the user's save, Dec 8, 2026: reading the recipe
-- every sample made a sample cost several microseconds).
function M.sample(db, unit, tick, state)
  local m = db.machines[unit]
  if m then M.sample_m(m, tick, state) end
end

-- The same, given the machine.
function M.sample_m(m, tick, state)
  local span = m.last and math.min(tick - m.last, ring.BUCKET) or M.PERIOD
  m.h = m.h or ring.new()
  ring.add_sample(m.h, tick, state, span)
  m.last = tick
  if m.state ~= state then
    m.state = state
    m.since = tick
  end
end

-- One crafts read, once a minute: the recipe key ("name@quality", or false for none),
-- products_finished, and what's needed to judge it. prod is the total productivity (0.5 for
-- +50%), energy the recipe's time in seconds. A changed recipe starts the figures afresh, so
-- a change is noticed up to a minute late.
function M.crafts(db, unit, tick, recipe, pf, speed, prod, energy)
  local m = db.machines[unit]
  if not m then return end
  if m.recipe ~= nil and m.recipe ~= recipe then restart(m, tick) end
  m.recipe = recipe
  if not recipe then return end
  if m.pf and pf >= m.pf then
    m.h = m.h or ring.new()
    ring.add_crafts_over(m.h, m.crafts_last, tick, pf - m.pf)
  elseif not m.pf then
    m.crafts_since = tick   -- the first read only sets the baseline
  end
  m.crafts_last = tick
  m.pf, m.speed, m.prod, m.energy = pf, speed, prod, energy
end

---------------------------------------------------------------------------
-- Figures
---------------------------------------------------------------------------

-- A machine's figures over the last `minutes` as plain numbers, no tables (the window's jobs
-- call this for every machine): the five state counts, normal crafts per minute (nil when it
-- can't be worked out), the crafts per minute the working share allows (nil likewise), and
-- the normal crafts and finished crafts counted.
function M.quick(m, now, minutes)
  local packed, _, finished = ring.window_packed(m.h, now, minutes)
  local c1, c2, c3, c4, c5 = ring.unpack5(packed)
  -- Normal crafts: products_finished counts bonus crafts too (spec section 4a).
  local crafts = finished / (1 + (m.prod or 0))
  local per_min, possible
  -- Crafts are counted only at the reads, so the rate's span ends at the last read, not now.
  local since, last = m.crafts_since, m.crafts_last
  if since and last then
    local span = ring.covered(now, minutes, since) - (now - last)
    if span > 0 then per_min = crafts * 3600 / span end
  end
  -- Performance compares two rates: crafts per minute (counted since the first crafts read)
  -- against what the working share allows (sampled since the first sample). Comparing totals
  -- would mix two spans up to a minute apart.
  local speed, energy = m.speed, m.energy
  if per_min and speed and energy and speed > 0 and energy > 0 and c1 > 0 then
    possible = (c1 / (c1 + c2 + c3 + c4 + c5)) * speed * 60 / energy
  end
  return c1, c2, c3, c4, c5, per_min, possible, crafts, finished
end

-- Performance as the window shows it (decided Dec 12, 2026). The working share is sampled, so
-- the raw figure is noisy: its relative error is about sqrt((1 - p) / working samples), plus
-- one craft in the crafts counted. A raw figure within 2 sigma of 100% or above it shows as
-- 100%: a machine can't craft faster than its speed allows, and a figure above 100% reads as
-- the mod counting wrong. Below that, the figure shows as it is. Under MIN_WORKING working
-- samples it shows "–". Returns the shown figure (or nil), the raw figure, and sigma.
M.MIN_WORKING = 10
function M.performance(per_min, possible, c1, total, crafts)
  if not (per_min and possible and possible > 0) then return nil end
  local raw = per_min / possible
  local p = total > 0 and c1 / total or 0
  local var = c1 > 0 and (1 - p) / c1 or 1
  if crafts and crafts > 0 then var = var + 1 / (crafts * crafts) end
  local sigma = math.sqrt(var)
  if c1 < M.MIN_WORKING then return nil, raw, sigma end
  if raw >= 1 - 2 * sigma then return 1, raw, sigma end
  return raw, raw, sigma
end

-- A machine's figures over the last `minutes` (spec section 5.3), as a table. Shares are of
-- all samples (down) or of the samples not down (working, starved, blocked, other);
-- performance and rates are nil when they can't be worked out.
function M.figures(m, now, minutes)
  local c1, c2, c3, c4, c5, per_min, possible, crafts, finished = M.quick(m, now, minutes)
  local counts = { c1, c2, c3, c4, c5 }
  local total = c1 + c2 + c3 + c4 + c5
  local f = { samples = total, counts = counts, enough = total >= M.MIN_SAMPLES, finished = finished }
  if total == 0 then return f end
  local up = total - c4
  f.availability = up / total
  f.down = c4 / total
  if up > 0 then
    f.working = c1 / up
    f.starved = c2 / up
    f.blocked = c3 / up
    f.other = c5 / up
  end
  f.crafts = crafts
  f.crafts_per_min = per_min
  if possible then
    f.possible_per_min = possible
    f.performance, f.performance_raw, f.performance_sigma = M.performance(per_min, possible, c1, total, crafts)
  end
  return f
end

-- What the machine consumes per minute, from its normal crafts and its recipe's ingredients
-- ({ { type, name, amount }, ... }): { ["iron-plate"] = 24, ... }.
function M.consumption(f, ingredients)
  local out = {}
  if not f.crafts_per_min then return out end
  for _, ing in pairs(ingredients) do
    out[ing.name] = (out[ing.name] or 0) + ing.amount * f.crafts_per_min
  end
  return out
end

return M
