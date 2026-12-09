-- The Machines tab's list (spec section 6.1), worked out as a job a step a tick. Pure Lua: the
-- job is plain data (it lives in storage, so every multiplayer client does the same work), and
-- the GUI passes in what needs the game (the ingredient test).
--
-- opts = {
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

local function recipe_name(key)
  return key and key:match("^(.-)@") or nil
end
M.recipe_name = recipe_name

local function key_of(sort, m, f, now)
  if sort == "machine" then return m.name end
  if sort == "recipe" then return m.recipe or "" end
  if sort == "now" then return now - (m.since or now) end
  if sort == "crafts" then return f.crafts_per_min or -1 end
  if sort == "availability" then return f.availability or -1 end
  return f[sort] or -1
end

function M.new_job(opts)
  return {
    opts = opts, i = 1, rows = {},
    totals = { n = 0, counts = { 0, 0, 0, 0, 0 }, crafts = 0, possible = 0, per_min = 0 },
  }
end

-- One step: up to STEP machines of the list. uses(recipe_name, ingredient) -> bool answers the
-- ingredient filter. Returns true when the job is done.
function M.step(db, job, now, uses)
  local o = job.opts
  local list, machines = db.list, db.machines
  local last = math.min(#list, job.i + M.STEP - 1)
  for i = job.i, last do
    local unit = list[i]
    local m = machines[unit]
    if m and m.surface == o.surface
      and (not o.kind or m.name == o.kind)
      and (not o.now_state or m.state == o.now_state)
      and (not o.recipe or recipe_name(m.recipe) == o.recipe)
      and (not o.quality or (m.recipe and m.recipe:match("@(.*)$") == o.quality))
      and (not o.ingredient or (m.recipe and uses(recipe_name(m.recipe), o.ingredient))) then
      local f = model.figures(m, now, o.minutes)
      local t = job.totals
      t.n = t.n + 1
      for s = 1, 5 do t.counts[s] = t.counts[s] + f.counts[s] end
      t.per_min = t.per_min + (f.crafts_per_min or 0)
      if f.possible_per_min then
        t.crafts = t.crafts + f.crafts_per_min
        t.possible = t.possible + f.possible_per_min
      end
      job.rows[#job.rows + 1] = { unit, key_of(o.sort, m, f, now), f.enough and 1 or 0 }
    end
  end
  job.i = last + 1
  return job.i > #list
end

-- The finished list: the first MAX_ROWS units in sort order, the number that matched, and the
-- totals as figures. Machines with enough samples come first; few-sample ones after them.
function M.finish(job)
  local desc = job.opts.descending
  table.sort(job.rows, function(a, b)
    if a[3] ~= b[3] then return a[3] > b[3] end
    if a[2] ~= b[2] then
      if desc then return a[2] > b[2] end
      return a[2] < b[2]
    end
    return a[1] < b[1]
  end)
  local units = {}
  for i = 1, math.min(M.MAX_ROWS, #job.rows) do units[i] = job.rows[i][1] end
  return units, #job.rows, M.totals(job.totals)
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
  return { rows = {}, n = 0, rate = 0, counts = { 0, 0, 0, 0, 0 }, crafts = 0, possible = 0, per_min = 0 }
end

function M.new_items_job(opts)
  return { opts = opts, i = 1, used = new_side(), made = new_side(), items = true }
end

local function add_to(side, unit, r, f)
  side.n = side.n + 1
  side.rate = side.rate + r
  for s = 1, 5 do side.counts[s] = side.counts[s] + f.counts[s] end
  side.rows[#side.rows + 1] = { unit, r, f.enough and 1 or 0 }
end

-- What one machine takes and makes of the item a minute: used, made (nil when it doesn't).
-- made: every finished craft, bonus ones too, yields the product, except the part ignored by
-- productivity, which only normal crafts yield.
function M.item_rates(m, f, entry)
  local normal = f.crafts_per_min or 0
  local used, made
  if entry.used and entry.used > 0 then used = entry.used * normal end
  if entry.made and entry.made > 0 then
    local prod = m.prod or 0
    made = entry.made * normal * (1 + prod) - math.min(entry.ignored or 0, entry.made) * normal * prod
  end
  return used, made
end

function M.step_items(db, job, now, io)
  local o = job.opts
  local item = o.item
  local key = item.type .. "/" .. item.name
  local list, machines = db.list, db.machines
  local last = math.min(#list, job.i + M.STEP - 1)
  for i = job.i, last do
    local m = machines[list[i]]
    local rk = m and m.surface == o.surface and m.recipe
    if rk then
      local name, quality = rk:match("^(.-)@(.*)$")
      if item.type == "fluid" or quality == (item.quality or "normal") then
        local entry = io(name)[key]
        if entry then
          local f = model.figures(m, now, o.minutes)
          local used, made = M.item_rates(m, f, entry)
          if entry.used and entry.used > 0 then add_to(job.used, m.unit, used or 0, f) end
          if entry.made and entry.made > 0 then add_to(job.made, m.unit, made or 0, f) end
        end
      end
    end
  end
  job.i = last + 1
  return job.i > #list
end

-- Each side: the first MAX_ROWS rows as { unit, rate } in order of rate, largest first (few-
-- sample machines after the others), how many machines, the side's total rate and its figures.
local function finish_side(side)
  table.sort(side.rows, function(a, b)
    if a[3] ~= b[3] then return a[3] > b[3] end
    if a[2] ~= b[2] then return a[2] > b[2] end
    return a[1] < b[1]
  end)
  local rows = {}
  for i = 1, math.min(M.MAX_ROWS, #side.rows) do rows[i] = { side.rows[i][1], side.rows[i][2] } end
  local totals = M.totals(side)
  return { rows = rows, count = side.n, rate = side.rate, totals = totals }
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
  if t.possible > 0 then f.performance = t.crafts / t.possible end
  return f
end

return M
