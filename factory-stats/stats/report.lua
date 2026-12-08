-- A text dump of the data layer, for development (/fstats-data). Pure Lua: where(m) and the
-- extra lines come from the caller.
local model = require("stats/model")

local M = {}

local function pct(x)
  return x and string.format("%3d%%", math.floor(x * 100 + 0.5)) or "   -"
end

local function line(f)
  return string.format("avail %s | work %s  starved %s  blocked %s  other %s | perf %s | %5.1f crafts/min | %d samples%s",
    pct(f.availability), pct(f.working), pct(f.starved), pct(f.blocked), pct(f.other), pct(f.performance),
    f.crafts_per_min or 0, f.samples, f.enough and "" or " (few)")
end
M.line = line

-- Sums figures over machines: their sample counts, crafts and possible crafts.
local function add(total, f)
  total.n = total.n + 1
  for s = 1, 5 do total.counts[s] = total.counts[s] + f.counts[s] end
  total.per_min = total.per_min + (f.crafts_per_min or 0)
  if f.possible_per_min then
    -- Performance of a group: its crafts per minute against what its working time allows,
    -- over the machines where both are known.
    total.crafts = total.crafts + f.crafts_per_min
    total.possible = total.possible + f.possible_per_min
  end
end

local function shares(total)
  local c = total.counts
  local all = c[1] + c[2] + c[3] + c[4] + c[5]
  local up = all - c[4]
  local f = { samples = all, enough = all >= model.MIN_SAMPLES, crafts_per_min = total.per_min }
  if all > 0 then f.availability = up / all end
  if up > 0 then
    f.working, f.starved, f.blocked, f.other = c[1] / up, c[2] / up, c[3] / up, c[5] / up
  end
  if total.possible > 0 then f.performance = total.crafts / total.possible end
  return f
end

function M.text(db, now, minutes, where, extra)
  local out = {}
  local function put(s) out[#out + 1] = s end
  put(string.format("Factory Stats data layer, tick %d, window %d min. Machines: %d. Surfaces still to scan: %d.",
    now, minutes, #db.list, db.scan and #db.scan or 0))
  for _, l in ipairs(extra or {}) do put(l) end
  put("")

  local by_kind, figures = {}, {}
  for _, unit in ipairs(db.list) do
    local m = db.machines[unit]
    local f = model.figures(m, now, minutes)
    figures[unit] = f
    local t = by_kind[m.name]
    if not t then
      t = { n = 0, counts = { 0, 0, 0, 0, 0 }, crafts = 0, possible = 0, per_min = 0 }
      by_kind[m.name] = t
    end
    add(t, f)
  end

  put("== By machine kind (all its machines together) ==")
  local kinds = {}
  for k in pairs(by_kind) do kinds[#kinds + 1] = k end
  table.sort(kinds)
  for _, k in ipairs(kinds) do
    put(string.format("  %-24s %5d  %s", k, by_kind[k].n, line(shares(by_kind[k]))))
  end
  put("")

  -- Most starved first (the Machines tab's default sort, spec section 6.1).
  local rows = {}
  for _, unit in ipairs(db.list) do
    local f = figures[unit]
    if f.enough and f.starved and f.starved > 0 then rows[#rows + 1] = unit end
  end
  table.sort(rows, function(a, b)
    local fa, fb = figures[a], figures[b]
    if fa.starved ~= fb.starved then return fa.starved > fb.starved end
    return a < b
  end)
  put(string.format("== Most starved machines (%d starved some of the time, with enough samples) ==", #rows))
  for i = 1, math.min(25, #rows) do
    local m = db.machines[rows[i]]
    put(string.format("  %s %s %s: %s", m.name, where(m), tostring(m.recipe), line(figures[rows[i]])))
  end
  put("")
  return table.concat(out, "\n"), figures
end

return M
