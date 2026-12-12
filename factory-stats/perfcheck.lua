-- /fstats-data perf [minutes] (development, read-only, any save): why performance reads above
-- 100%. Picks up to 40 machines on the player's surface (the window's figures over the last
-- hour pick them) and reads each one's status every tick for the given minutes (default 10):
--   over:  performance above 105% in the last hour, highest first (up to 15);
--   busy:  working at least half the time, one per recipe (up to 15);
--   fast:  the shortest crafts that work at least 10% of the time, one per recipe (up to 10).
-- For each it reports the exact working time, the crafts made and so the exact performance,
-- beside what the window shows for the same minutes and for the last hour. It also counts the
-- short breaks out of working (5 ticks or less, the gaps between crafts) and which statuses
-- fill them, and whether speed, productivity or recipe changed during the run.
-- Nothing is written to storage: a reload part-way ends the run without a report.
local model = require("stats/model")
local collect = require("stats/collect")

local M = {}

local FILE = "factory-stats-perf.txt"
local SHORT = 5          -- a break out of working this long or less counts as a gap
local LIMITS = { over = 15, busy = 15, fast = 10 }

local run = nil          -- the run in progress, outside storage
local state_of_value = nil

local function states()
  if not state_of_value then
    state_of_value = {}
    for name, value in pairs(defines.entity_status) do state_of_value[value] = { name = name, state = model.state_of(name) } end
  end
  return state_of_value
end

local function nm(x)
  if x == nil then return "normal" end
  if type(x) == "string" then return x end
  return x.name
end

-- The same productivity the data layer uses: the entity's plus the recipe's research bonus,
-- capped at the recipe's maximum.
local function productivity(e, name)
  local r = e.force.recipes[name]
  local p = prototypes.recipe[name]
  local prod = (e.productivity_bonus or 0) + (r and r.productivity_bonus or 0)
  if p and p.maximum_productivity and prod > p.maximum_productivity then prod = p.maximum_productivity end
  return prod
end

local function read_fixed(e)
  local name, quality, proto = collect.recipe_of(e)
  if not name then return nil end
  local p = prototypes.recipe[name]
  return {
    recipe = name .. "@" .. nm(quality),
    name = name,
    speed = e.crafting_speed,
    prod = productivity(e, name),
    energy = p and p.energy or 0,
  }
end

local function pct(x) return x and string.format("%.1f%%", x * 100) or "-" end

local function where(e)
  if not (e and e.valid) then return "(gone)" end
  return string.format("[gps=%d,%d,%s]", math.floor(e.position.x), math.floor(e.position.y), e.surface.name)
end

---------------------------------------------------------------------------
-- Choosing the machines
---------------------------------------------------------------------------
local function choose(player)
  local db = collect.db()
  local s = db.by_surface and db.by_surface[player.surface.index]
  if not s then return {} end
  local now = game.tick
  local cands = {}
  for _, unit in ipairs(s.list) do
    local m = db.machines[unit]
    local e = m and m.e
    if e and e.valid then
      local f = model.figures(m, now, 60)
      local fx = read_fixed(e)
      if fx and fx.energy > 0 and fx.speed > 0 then
        cands[#cands + 1] = { unit = unit, m = m, e = e, f = f, fx = fx, craft = fx.energy / fx.speed }
      end
    end
  end

  local picked, seen = {}, {}
  local function take(c, group)
    if seen[c.unit] then return false end
    seen[c.unit] = true
    picked[#picked + 1] = { unit = c.unit, m = c.m, e = c.e, group = group, hour_before = c.f }
    return true
  end

  local over = {}
  for _, c in ipairs(cands) do
    if c.f.performance_raw and c.f.performance_raw > 1.05 then over[#over + 1] = c end
  end
  table.sort(over, function(a, b) return a.f.performance_raw > b.f.performance_raw end)
  for i = 1, math.min(LIMITS.over, #over) do take(over[i], "over") end

  local function one_per_recipe(list, group, limit)
    local recipes, n = {}, 0
    for _, c in ipairs(list) do
      if n >= limit then break end
      if not recipes[c.fx.recipe] and take(c, group) then
        recipes[c.fx.recipe] = true
        n = n + 1
      end
    end
  end

  local busy = {}
  for _, c in ipairs(cands) do
    if c.f.working and c.f.working >= 0.5 and c.f.performance_raw then busy[#busy + 1] = c end
  end
  table.sort(busy, function(a, b) return a.f.working > b.f.working end)
  one_per_recipe(busy, "busy", LIMITS.busy)

  local fast = {}
  for _, c in ipairs(cands) do
    if c.f.working and c.f.working >= 0.1 then fast[#fast + 1] = c end
  end
  table.sort(fast, function(a, b) return a.craft < b.craft end)
  one_per_recipe(fast, "fast", LIMITS.fast)
  return picked
end

---------------------------------------------------------------------------
-- The run
---------------------------------------------------------------------------
function M.start(player, minutes)
  if run then
    player.print("Factory Stats: a performance check is already running.")
    return
  end
  minutes = math.max(1, math.min(60, minutes or 10))
  local picked = choose(player)
  if #picked == 0 then
    player.print("Factory Stats: no machines with figures on this surface yet.")
    return
  end
  local S = states()
  for _, p in ipairs(picked) do
    local e = p.e
    p.fx = read_fixed(e)
    p.pf0 = e.products_finished
    p.prog0 = e.crafting_progress or 0
    p.speed_min, p.speed_max = p.fx.speed, p.fx.speed
    p.prod_min, p.prod_max = p.fx.prod, p.fx.prod
    p.ticks = { 0, 0, 0, 0, 0 }
    p.gap_ticks, p.gaps, p.breaks = 0, 0, 0
    p.gap_status = {}
    p.run_len, p.run_status = 0, nil   -- the current break out of working
    local st = S[e.status]
    p.last_state = st and st.state or model.OTHER
  end
  run = { player = player.index, start = game.tick, stop = game.tick + minutes * 3600, minutes = minutes, picked = picked }
  player.print(string.format("Factory Stats: reading %d machines every tick for %d min. Keep the game running; the report goes to script-output/%s.",
    #picked, minutes, FILE))
end

local function end_break(p, working_now)
  if p.run_len > 0 then
    p.breaks = p.breaks + 1
    if working_now and p.run_len <= SHORT then
      p.gaps = p.gaps + 1
      p.gap_ticks = p.gap_ticks + p.run_len
      for name, n in pairs(p.run_status) do p.gap_status[name] = (p.gap_status[name] or 0) + n end
    end
  end
  p.run_len, p.run_status = 0, nil
end

function M.on_tick(e)
  if not run then return end
  local S = states()
  local check = (e.tick - run.start) % 60 == 0
  for _, p in ipairs(run.picked) do
    local ent = p.e
    if not p.lost then
      if not ent.valid then
        p.lost = "removed"
      else
        local st = S[ent.status]
        local state = st and st.state or model.OTHER
        p.ticks[state] = p.ticks[state] + 1
        if state == 1 then
          end_break(p, true)
        else
          p.run_len = p.run_len + 1
          p.run_status = p.run_status or {}
          local name = st and st.name or "?"
          p.run_status[name] = (p.run_status[name] or 0) + 1
          if p.run_len > SHORT then p.run_status = {} end   -- only short breaks' statuses are kept
        end
        if check then
          local fx = read_fixed(ent)
          if not fx or fx.recipe ~= p.fx.recipe then
            p.lost = "recipe changed"
          else
            if fx.speed < p.speed_min then p.speed_min = fx.speed end
            if fx.speed > p.speed_max then p.speed_max = fx.speed end
            if fx.prod < p.prod_min then p.prod_min = fx.prod end
            if fx.prod > p.prod_max then p.prod_max = fx.prod end
          end
        end
      end
    end
  end
  if e.tick >= run.stop then M.finish() end
end

function M.finish()
  local r = run
  run = nil
  local now = game.tick
  local span = now - r.start
  local lines = {
    string.format("Factory Stats performance check, ticks %d to %d (%d min), %d machines. Exact = every tick read here; window = the mod's sampled figures.",
      r.start, now, r.minutes, #r.picked),
    "Columns: group | machine | recipe | craft s | exact working | exact perf | perf with short gaps as working | window perf (same minutes) | window perf (last hour, at start) | window working (same minutes) | short gaps: count, ticks, statuses | speed / productivity changes",
    "",
  }
  local sums = {}
  for _, p in ipairs(r.picked) do
    local e = p.e
    if p.lost or not e.valid then
      lines[#lines + 1] = string.format("%-5s %s %s: dropped (%s)", p.group, where(e), p.fx.recipe, p.lost or "removed")
    else
      end_break(p, false)
      local fx = p.fx
      local d_pf = e.products_finished - p.pf0
      local normal = d_pf / (1 + fx.prod) + ((e.crafting_progress or 0) - p.prog0)
      local working = p.ticks[1]
      local possible = fx.speed * (working / 60) / fx.energy
      local possible_gaps = fx.speed * ((working + p.gap_ticks) / 60) / fx.energy
      local exact = possible > 0 and normal / possible or nil
      local exact_gaps = possible_gaps > 0 and normal / possible_gaps or nil
      local m = collect.db().machines[p.unit]
      local wf = m and model.figures(m, now, r.minutes) or {}
      local parts = {}
      for name, n in pairs(p.gap_status) do parts[#parts + 1] = name .. " " .. n end
      table.sort(parts)
      local changed = {}
      if p.speed_max - p.speed_min > 1e-9 then changed[#changed + 1] = string.format("speed %.3f-%.3f", p.speed_min, p.speed_max) end
      if p.prod_max - p.prod_min > 1e-9 then changed[#changed + 1] = string.format("prod %.3f-%.3f", p.prod_min, p.prod_max) end
      lines[#lines + 1] = string.format("%-5s %s %s | %.3f s | %s | %s | %s | %s | %s | %s | gaps %d, %d ticks (%s) | %s",
        p.group, where(e), fx.recipe, fx.energy / fx.speed, pct(working / span), pct(exact), pct(exact_gaps),
        pct(wf.performance_raw), pct(p.hour_before.performance_raw), pct(wf.working and wf.working * (wf.availability or 1)),
        p.gaps, p.gap_ticks, #parts > 0 and table.concat(parts, ", ") or "none",
        #changed > 0 and table.concat(changed, "; ") or string.format("speed %.3f, prod %.3f, steady", fx.speed, fx.prod))
      local g = sums[p.group] or { n = 0, exact = 0, gaps = 0, window = 0, nw = 0, over = 0 }
      sums[p.group] = g
      if exact then
        g.n = g.n + 1
        g.exact = g.exact + exact
        g.gaps = g.gaps + (exact_gaps or exact)
        if exact > 1.01 then g.over = g.over + 1 end
      end
      if wf.performance_raw then
        g.nw = g.nw + 1
        g.window = g.window + wf.performance_raw
      end
    end
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Averages by group:"
  for _, group in ipairs({ "over", "busy", "fast" }) do
    local g = sums[group]
    if g and g.n > 0 then
      lines[#lines + 1] = string.format("  %-5s %2d machines: exact perf %s (%d above 101%%), with short gaps as working %s; window perf %s",
        group, g.n, pct(g.exact / g.n), g.over, pct(g.gaps / g.n), g.nw > 0 and pct(g.window / g.nw) or "-")
    end
  end
  helpers.write_file(FILE, table.concat(lines, "\n") .. "\n")
  local player = game.get_player(r.player)
  if player then player.print("Factory Stats: performance check done, script-output/" .. FILE .. ".") end
end

function M.running() return run ~= nil end

return M
