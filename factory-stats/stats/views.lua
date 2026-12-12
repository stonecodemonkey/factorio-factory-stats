-- The window's lists (spec section 6), worked out as jobs a step a tick. Pure Lua: a job is
-- plain data (it lives in storage, so every multiplayer client does the same work), and the
-- GUI passes in what needs the game (the ingredient test, the recipes' ingredients and
-- products).
--
-- A job keeps only the rows it will show (the best MAX_ROWS so far, in order) and counts the
-- rest, and reads each machine's figures as plain numbers (model.quick): at 10,000 machines,
-- keeping every row and sorting them all cost about 3.5 µs a machine, 35 ms a refresh
-- (measured outside the game, Dec 9, 2026).
--
-- Machines tab, opts = {
--   surface,                  surface index
--   minutes,                  the window
--   now_state,                nil, or only machines whose last sample was this state (1 to 5)
--   kind,                     nil, or only this machine name
--   recipe,                   nil, or only machines with this recipe (name, any quality)
--   ingredient,               nil, or only machines whose recipe uses this item or fluid
--   quality,                  nil, or only machines whose recipe runs at this quality
--   sort, descending,         a key of KEYS
-- }
local model = require("stats/model")

local M = {}

M.STEP = 300        -- machines looked at per tick
M.MAX_ROWS = 50     -- rows shown; the rest are counted

-- Sort keys. The default is "starved", most first (decided Dec 8, 2026).
M.KEYS = { "machine", "recipe", "now", "availability", "working", "starved", "blocked", "performance", "crafts" }

local MIN_SAMPLES = model.MIN_SAMPLES
local quick = model.quick

-- "name@quality" split once per key, outside storage (it only caches a pure function): a
-- pattern match per machine made new strings every time.
local names, qualities = {}, {}
local function split(key)
  local n = names[key]
  if n == nil then
    local name, quality = key:match("^(.-)@(.*)$")
    names[key], qualities[key] = name or false, quality or false
    return name, quality
  end
  return n or nil, qualities[key] or nil
end

local function recipe_name(key)
  if not key then return nil end
  return (split(key))
end
M.recipe_name = recipe_name

local function recipe_quality(key)
  if not key then return nil end
  local _, q = split(key)
  return q
end

---------------------------------------------------------------------------
-- The best rows so far: { unit, key, enough } in order, at most MAX_ROWS. Machines with enough
-- samples come first, then by key (descending or not), then by unit.
---------------------------------------------------------------------------
local function before(e1, k1, u1, e2, k2, u2, desc)
  if e1 ~= e2 then return e1 > e2 end
  if k1 ~= k2 then
    if desc then return k1 > k2 end
    return k1 < k2
  end
  return u1 < u2
end

local function offer(top, unit, key, enough, desc)
  local n = #top
  if n >= M.MAX_ROWS then
    local w = top[n]
    if not before(enough, key, unit, w[3], w[2], w[1], desc) then return end
    top[n] = nil
    n = n - 1
  end
  local i = n
  while i >= 1 do
    local r = top[i]
    if not before(enough, key, unit, r[3], r[2], r[1], desc) then break end
    top[i + 1] = r
    i = i - 1
  end
  top[i + 1] = { unit, key, enough }
end

---------------------------------------------------------------------------
-- Machines tab
---------------------------------------------------------------------------
function M.new_job(opts)
  return {
    opts = opts, i = 1, top = {}, n = 0,
    totals = { n = 0, counts = { 0, 0, 0, 0, 0 }, crafts = 0, possible = 0, per_min = 0 },
  }
end

-- The sort key from the plain figures; -1 where a figure can't be worked out.
local function key_of(sort, m, now, c1, c2, c3, c4, c5, per_min, possible, crafts)
  if sort == "machine" then return m.name end
  if sort == "recipe" then return m.recipe or "" end
  if sort == "now" then return now - (m.since or now) end
  if sort == "crafts" then return per_min or -1 end
  local total = c1 + c2 + c3 + c4 + c5
  if sort == "performance" then
    -- The figure shown, so the order matches the column.
    return model.performance(per_min, possible, c1, total, crafts) or -1
  end
  if total == 0 then return -1 end
  local up = total - c4
  if sort == "availability" then return up / total end
  if up == 0 then return -1 end
  if sort == "working" then return c1 / up end
  if sort == "starved" then return c2 / up end
  if sort == "blocked" then return c3 / up end
  return -1
end

-- One step: up to STEP machines of the list. uses(recipe_name, ingredient) -> bool answers the
-- ingredient filter. Returns true when the job is done.
function M.step(db, job, now, uses)
  local o = job.opts
  local list, machines = model.surface_list(db, o.surface), db.machines
  local surface, kind, now_state, recipe, ingredient, quality = o.surface, o.kind, o.now_state, o.recipe, o.ingredient, o.quality
  local minutes, sort, desc = o.minutes, o.sort, o.descending
  local t, top = job.totals, job.top
  local counts = t.counts
  local last = math.min(#list, job.i + M.STEP - 1)
  for i = job.i, last do
    local unit = list[i]
    local m = machines[unit]
    if m and m.surface == surface
      and (not kind or m.name == kind)
      and (not now_state or m.state == now_state)
      and (not recipe or recipe_name(m.recipe) == recipe)
      and (not quality or recipe_quality(m.recipe) == quality)
      and (not ingredient or (m.recipe and uses(recipe_name(m.recipe), ingredient))) then
      local c1, c2, c3, c4, c5, per_min, possible, crafts = quick(m, now, minutes)
      t.n = t.n + 1
      counts[1], counts[2], counts[3], counts[4], counts[5] =
        counts[1] + c1, counts[2] + c2, counts[3] + c3, counts[4] + c4, counts[5] + c5
      t.per_min = t.per_min + (per_min or 0)
      if possible then
        t.crafts = t.crafts + per_min
        t.possible = t.possible + possible
      end
      local enough = (c1 + c2 + c3 + c4 + c5) >= MIN_SAMPLES and 1 or 0
      offer(top, unit, key_of(sort, m, now, c1, c2, c3, c4, c5, per_min, possible, crafts), enough, desc)
    end
  end
  job.i = last + 1
  return job.i > #list
end

-- The finished list: the first MAX_ROWS units in sort order, the number that matched, and the
-- totals as figures.
function M.finish(job)
  local units = {}
  for i, r in ipairs(job.top) do units[i] = r[1] end
  return units, job.totals.n, M.totals(job.totals)
end

---------------------------------------------------------------------------
-- The Items tab's lists (spec section 6.2): the machines that consume one item or fluid and
-- the machines that make it, each with its rate over the window.
--
-- opts = { surface, minutes, item = { type = "item" or "fluid", name, quality } }
-- io(recipe_name) -> { ["item/iron-plate"] = { used = per normal craft, made = per craft,
--   ignored = the part of made that productivity doesn't add to }, ... }, from the prototypes.
-- An item ingredient or product has the recipe's quality; a fluid has none. Products made at a
-- higher quality by quality modules are not followed (they show under the recipe's quality).
---------------------------------------------------------------------------
local function new_side()
  return { top = {}, n = 0, rate = 0, counts = { 0, 0, 0, 0, 0 }, crafts = 0, possible = 0, per_min = 0 }
end

function M.new_items_job(opts)
  return { opts = opts, i = 1, used = new_side(), made = new_side(), items = true }
end

local function add_to(side, unit, r, c1, c2, c3, c4, c5)
  side.n = side.n + 1
  side.rate = side.rate + r
  local counts = side.counts
  counts[1], counts[2], counts[3], counts[4], counts[5] =
    counts[1] + c1, counts[2] + c2, counts[3] + c3, counts[4] + c4, counts[5] + c5
  offer(side.top, unit, r, (c1 + c2 + c3 + c4 + c5) >= MIN_SAMPLES and 1 or 0, true)
end

-- What one machine takes and makes of the item a minute: used, made (nil when it doesn't).
-- normal is its normal crafts a minute. made: every finished craft, bonus ones too, yields the
-- product, except the part ignored by productivity, which only normal crafts yield.
function M.item_rates(m, normal, entry)
  normal = normal or 0
  local used, made
  if entry.used and entry.used > 0 then used = entry.used * normal end
  if entry.made and entry.made > 0 then
    local prod = m.prod or 0
    made = entry.made * normal * (1 + prod) - math.min(entry.ignored or 0, entry.made) * normal * prod
  end
  return used, made
end

-- Each recipe key's entry for the item (or false), remembered for the job: a surface has a few
-- hundred recipe keys, so most machines cost one lookup (the stress factory, Dec 9, 2026: 7 to
-- 11 ms for 10,000 machines, splitting every key and calling io for each).
local function entry_for(job, rk, io)
  local memo = job.memo
  if not memo then
    memo = {}
    job.memo = memo
  end
  local entry = memo[rk]
  if entry == nil then
    entry = false
    local item = job.opts.item
    local name, quality = split(rk)
    if name and (item.type == "fluid" or quality == (item.quality or "normal")) then
      entry = io(name)[item.type .. "/" .. item.name] or false
    end
    memo[rk] = entry
  end
  return entry
end

function M.step_items(db, job, now, io)
  local o = job.opts
  local minutes = o.minutes
  local list, machines = model.surface_list(db, o.surface), db.machines
  local last = math.min(#list, job.i + M.STEP - 1)
  for i = job.i, last do
    local unit = list[i]
    local m = machines[unit]
    local rk = m and m.recipe
    if rk then
      local entry = entry_for(job, rk, io)
      if entry then
        local c1, c2, c3, c4, c5, per_min = quick(m, now, minutes)
        local used, made = M.item_rates(m, per_min, entry)
        if used then add_to(job.used, unit, used, c1, c2, c3, c4, c5) end
        if made then add_to(job.made, unit, made, c1, c2, c3, c4, c5) end
      end
    end
  end
  job.i = last + 1
  return job.i > #list
end

-- Each side: the first MAX_ROWS rows as { unit, rate } in order of rate, largest first (few-
-- sample machines after the others), how many machines, the side's total rate and its figures.
local function finish_side(side)
  local rows = {}
  for i, r in ipairs(side.top) do rows[i] = { r[1], r[2] } end
  return { rows = rows, count = side.n, rate = side.rate, totals = M.totals(side) }
end

function M.finish_items(job)
  return finish_side(job.used), finish_side(job.made)
end

function M.totals(t)
  local c = t.counts
  local all = c[1] + c[2] + c[3] + c[4] + c[5]
  local up = all - c[4]
  local f = { n = t.n, samples = all, enough = all >= model.MIN_SAMPLES, crafts_per_min = t.per_min }
  if all > 0 then f.availability = up / all end
  if up > 0 then
    f.working, f.starved, f.blocked, f.other = c[1] / up, c[2] / up, c[3] / up, c[5] / up
  end
  if t.possible > 0 then
    f.performance, f.performance_raw, f.performance_sigma = model.performance(t.crafts, t.possible, c[1], all)
  end
  return f
end

return M
