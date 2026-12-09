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
