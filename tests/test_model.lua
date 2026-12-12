-- Tests for the data layer (stats/ring.lua, model.lua, report.lua). Run by run_tests.py.
local ring = require("stats/ring")
local model = require("stats/model")
local report = require("stats/report")

local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then passed = passed + 1
  else
    failed = failed + 1
    print("FAIL  " .. name .. (detail ~= nil and (": " .. tostring(detail)) or ""))
  end
end
local function eq(name, got, want) check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want)) end
local function near(name, got, want, tol)
  check(name, got and math.abs(got - want) <= (tol or 1e-6), "got " .. tostring(got) .. ", want " .. tostring(want))
end

local W, S, B, D, O = model.WORKING, model.STARVED, model.BLOCKED, model.DOWN, model.OTHER

---------------------------------------------------------------------------
-- ring
---------------------------------------------------------------------------
do
  local h = ring.new()
  eq("ring: 52 numbers", #h, ring.SIZE)
  for _ = 1, 60 do ring.add_sample(h, 100, W, 300) end
  for _ = 1, 3 do ring.add_sample(h, 100, O, 300) end
  local c, span = ring.window(h, 100, 5)
  eq("ring: 60 working", c[W], 60)
  eq("ring: 3 other", c[O], 3)
  eq("ring: span", span, 63 * 300)
  for _ = 1, 100 do ring.add_sample(h, 100, W, 300) end
  c = ring.window(h, 100, 5)
  eq("ring: a state stops at 85, others unchanged", c[W] .. "/" .. c[O], "85/3")
  ring.add_crafts(h, 100, 7)
  local _, _, crafts = ring.window(h, 100, 5)
  eq("ring: crafts", crafts, 7)

  -- Buckets: the window holds the current one and enough before it.
  eq("ring: 5 minutes covers 2 buckets", ring.buckets(5), 2)
  eq("ring: 60 minutes covers all 12", ring.buckets(60), 12)
  local g = ring.new()
  for t = 0, 3 * 3600 * 60, 300 do ring.add_sample(g, t, S, 300) end   -- 3 hours
  local now = 3 * 3600 * 60
  c = ring.window(g, now, 60)
  local want = 0
  for t = 0, now, 300 do
    if math.floor(t / ring.BUCKET) > math.floor(now / ring.BUCKET) - 12 then want = want + 1 end
  end
  eq("ring: an hour-old bucket is reused, never counted", c[S], want)
  c = ring.window(g, now + 2 * 3600 * 60, 60)
  eq("ring: nothing after two quiet hours", c[S], 0)
  -- Twelve full buckets: each state's sum stays in its own 10 bits.
  local f = ring.new()
  for b = 0, 11 do for s = 1, 5 do for _ = 1, ring.MAX_COUNT do ring.add_sample(f, b * ring.BUCKET, s, 1) end end end
  c = ring.window(f, 11 * ring.BUCKET, 60)
  eq("ring: 12 full buckets, no carry", table.concat(c, "/"), "1020/1020/1020/1020/1020")
  -- The running totals against the twelve buckets added up and against a log of every
  -- sample: samples every 300 ticks with gaps (a machine not sampled for a while), checked at
  -- many points, including just after a gap and in a new bucket before its first sample.
  local seed = 7
  local function rnd(n) seed = (seed * 16807) % 2147483647 return seed % n end
  local r = ring.new()
  local log = {}
  local tick = 50 * ring.BUCKET
  local agree_loop, agree_log, fast, checks = true, true, 0, 0
  for step = 1, 4000 do
    local gap = rnd(40) == 0 and rnd(2 * 3600 * 60) or 300
    tick = tick + gap
    local s = rnd(5) + 1
    ring.add_sample(r, tick, s, 300)
    if rnd(10) == 0 then ring.add_crafts(r, tick, 3) end
    log[#log + 1] = { tick, s }
    if step % 7 == 0 then
      local now = tick + rnd(600)
      checks = checks + 1
      local p = ring.plan(now, 60)
      local packed = ring.window_packed(r, now, 60)
      if r[52] == p[1] then fast = fast + 1 end
      local loop = ring.window_loop(r, p)
      if packed ~= loop then agree_loop = false end
      local want = { 0, 0, 0, 0, 0 }
      local n = math.floor(now / ring.BUCKET)
      for i = #log, 1, -1 do
        local b = math.floor(log[i][1] / ring.BUCKET)
        if b <= n - 12 then break end
        if b <= n then want[log[i][2]] = want[log[i][2]] + 1 end
      end
      local got = { ring.unpack5(packed) }
      for k = 1, 5 do if got[k] ~= want[k] then agree_log = false end end
    end
  end
  check("ring: running totals = the buckets added up", agree_loop)
  check("ring: running totals = every sample logged", agree_log)
  check("ring: most hour windows read the totals (" .. fast .. " of " .. checks .. ")", fast > checks / 2)
  local old = ring.new()
  for i = 49, 52 do old[i] = nil end
  old[17], old[18], old[19] = 100, 5 + 3 * 1024, 600   -- bucket 100 lives in slot 100 % 12 = 4
  old[33], old[34], old[35] = 80, 9, 300               -- 20 buckets older: empty after the upgrade
  ring.upgrade_sums(old)
  c = ring.window(old, 100 * ring.BUCKET, 60)
  eq("ring: totals added to an old ring", table.concat(c, "/") .. " " .. old[52] .. " " .. old[50], "5/3/0/0/0 100 600")
  -- A ring in the first format (7 bits a state) converts in place.
  local v1 = ring.new()
  v1[1], v1[2] = 0, 60 + 2 * 128 + 3 * 128 ^ 4
  ring.upgrade_v1(v1)
  c = ring.window(v1, 100, 5)
  eq("ring: upgraded from 7 bits", table.concat(c, "/"), "60/2/0/0/3")
end

---------------------------------------------------------------------------
-- The list and scheduling
---------------------------------------------------------------------------
local function machines(n)
  local db = model.new(0)
  for u = 1, n do model.add(db, { unit = u, name = "assembling-machine-3" }, 0) end
  return db
end

do
  local db = machines(1000)
  local seen = {}
  for tick = 1, 30 * model.PERIOD do
    for _, u in ipairs(model.due_samples(db, 50)) do seen[u] = (seen[u] or 0) + 1 end
  end
  local ok = 0
  for u = 1, 1000 do if seen[u] and seen[u] >= 29 and seen[u] <= 31 then ok = ok + 1 end end
  eq("schedule: 1,000 machines each sampled 30 times (+/-1) in 30 rounds", ok, 1000)

  -- The order changes from round to round.
  local first = {}
  for tick = 1, model.PERIOD do
    for _, u in ipairs(model.due_samples(db, 50)) do first[#first + 1] = u end
  end
  local second = {}
  for tick = 1, model.PERIOD do
    for _, u in ipairs(model.due_samples(db, 50)) do second[#second + 1] = u end
  end
  -- List order (memory locality), from a new start each round: the order breaks only where a
  -- round starts.
  local all = {}
  for _, u in ipairs(first) do all[#all + 1] = u end
  for _, u in ipairs(second) do all[#all + 1] = u end
  local breaks = 0
  for i = 2, #all do if all[i] ~= all[i - 1] % 1000 + 1 then breaks = breaks + 1 end end
  check("schedule: list order, broken only at round starts", breaks <= 3, breaks)

  local small = machines(7)
  local count = {}
  local times = {}
  for tick = 1, 100 * model.PERIOD do
    for _, u in ipairs(model.due_samples(small, 50)) do
      count[u] = (count[u] or 0) + 1
      if u == 1 then times[#times + 1] = tick % 600 end
    end
  end
  local all = true
  for u = 1, 7 do all = all and count[u] >= 99 and count[u] <= 101 end
  check("schedule: 7 machines, each once per 300 ticks on average", all)
  -- The jitter spreads one machine's samples over a 600-tick cycle, not onto a few points.
  local distinct = {}
  local n = 0
  for _, t in ipairs(times) do if not distinct[t] then distinct[t] = true n = n + 1 end end
  check("schedule: samples land on many points of a cycle", n > 40, n)

  -- The scenes' case (Dec 8, 2026): 8 machines working 48% of a 600-tick cycle. Locked
  -- samples read exactly 50%; spread ones find 48%.
  local scenes = machines(8)
  local working, total = 0, 0
  for tick = 1, 400 * model.PERIOD do
    for _, u in ipairs(model.due_samples(scenes, 50)) do
      if u == 3 then
        total = total + 1
        if tick % 600 < 288 then working = working + 1 end
      end
    end
  end
  near("schedule: samples of a machine on a 10 s cycle find its 48%", working / total, 0.48, 0.04)
  local steel = 0
  for tick = 1, 400 * model.PERIOD do
    for _, u in ipairs(model.due_samples(scenes, 50)) do
      if u == 5 and tick % 600 >= 480 then steel = steel + 1 end
    end
  end
  check("schedule: an idle fifth of a cycle is sampled", steel > 20, steel)

  local big = machines(30000)
  eq("schedule: the cap binds at 30,000 machines", #model.due_samples(big, 50), 50)

  -- Removing machines mid-round leaves no gaps and no repeats of the removed.
  local r = machines(100)
  model.due_samples(r, 50)
  for u = 1, 100, 3 do model.remove(r, u) end
  local bad = false
  for tick = 1, model.PERIOD do
    for _, u in ipairs(model.due_samples(r, 50)) do if not r.machines[u] then bad = true end end
  end
  check("schedule: removed machines aren't sampled", not bad)
  local okpos = true
  for i, u in ipairs(r.list) do okpos = okpos and r.pos[u] == i end
  check("list: positions right after removals", okpos and #r.list == 66, #r.list)
  eq("list: adding twice is refused", model.add(r, { unit = 2 }, 0), false)

  local c = machines(600)
  local reads = {}
  for tick = 1, model.CRAFTS_PERIOD do
    for _, u in ipairs(model.due_crafts(c)) do reads[u] = (reads[u] or 0) + 1 end
  end
  local each = true
  for u = 1, 600 do each = each and reads[u] == 1 end
  check("crafts: each machine read once a minute", each)
end

---------------------------------------------------------------------------
-- Observations and figures
---------------------------------------------------------------------------
-- Drives one machine: a state per sample (a function of the tick) every 300 ticks, and a
-- products_finished read every 3600.
local function drive(db, unit, t0, t1, state_at, pf_at, speed, prod, energy, recipe)
  for t = t0, t1 do
    if (t - t0) % model.PERIOD == 0 then model.sample(db, unit, t, state_at(t)) end
    if (t - t0) % model.CRAFTS_PERIOD == 0 then model.crafts(db, unit, t, recipe or "iron-gear-wheel@normal", pf_at(t), speed, prod, energy) end
  end
end

do
  -- A gear assembler at speed 1.25 working 48% of the time: 12 crafts per 600 ticks.
  local db = machines(1)
  local m = db.machines[1]
  local function state(t) return (t % 600) < 288 and W or S end
  local function pf(t) return math.floor(t / 600) * 12 end
  drive(db, 1, 0, 20 * 3600, state, pf, 1.25, 0, 0.5)
  local f = model.figures(m, 20 * 3600, 5)
  -- Samples every 300 ticks land on 0 and 300 of the 600-tick cycle only: aliasing gives 50%.
  near("figures: aligned samples alias to 50%", f.working, 0.5, 0.02)
  local f60 = model.figures(m, 20 * 3600, 60)
  eq("figures: availability 100%", f60.availability, 1)
  near("figures: 72 crafts a minute", f60.crafts_per_min, 72, 0.5)
  check("figures: enough samples over 20 minutes", f60.enough, f60.samples)

  -- Samples spread evenly over the cycle give the true share.
  local db2 = machines(1)
  for t = 0, 20 * 3600 do
    if t % 300 == 0 then
      local phase = (t * 7) % 600   -- a sample lands at a different point of the cycle each time
      model.sample(db2, 1, t, phase < 288 and W or S)
    end
    if t % 3600 == 0 then model.crafts(db2, 1, t, "g@normal", math.floor(t / 600) * 12, 1.25, 0, 0.5) end
  end
  local f2 = model.figures(db2.machines[1], 20 * 3600, 60)
  near("figures: spread samples find 48% working", f2.working, 0.48, 0.03)
  near("figures: performance 100% at 48% working", f2.performance, 1, 0.07)
end

do
  -- Productivity: products_finished counts bonus crafts; normal crafts are pf / (1 + prod).
  local db = machines(1)
  local function pf(t) return math.floor(t / 600) * 6 * 1.4 end
  drive(db, 1, 0, 20 * 3600, function() return W end, pf, 0.5, 0.4, 0.5)
  local f = model.figures(db.machines[1], 20 * 3600, 60)
  near("productivity: 36 normal crafts a minute from 50.4 counted", f.crafts_per_min, 36, 0.5)
  local use = model.consumption(f, { { type = "item", name = "iron-plate", amount = 2 } })
  near("consumption: 72 iron plates a minute", use["iron-plate"], 72, 1)
end

do
  -- Down counts against availability only; the other shares are of the time not down.
  local db = machines(1)
  local n = 0
  drive(db, 1, 0, 3600 * 10, function() n = n + 1; return (n % 4 == 0) and D or B end, function() return 0 end, 1, 0, 1)
  local f = model.figures(db.machines[1], 3600 * 10, 60)
  near("down: availability 75%", f.availability, 0.75, 0.02)
  eq("down: blocked is all the time up", f.blocked, 1)
  eq("down: no crafts, performance 0 not nil while working 0", f.performance, nil)
end

do
  -- A recipe change starts the figures afresh.
  local db = machines(1)
  local m = db.machines[1]
  model.crafts(db, 1, 0, "a@normal", 10, 1, 0, 1)
  for t = 0, 3600, 300 do model.sample(db, 1, t, W) end
  model.crafts(db, 1, 3700, "b@normal", 50, 1, 0, 1)
  eq("recipe change: crafts baseline is the new count", m.pf, 50)
  eq("recipe change: figures start at the change", m.first, 3700)
  eq("recipe change: no samples left", model.figures(m, 3700, 60).samples, 0)
  model.sample(db, 1, 3900, S)
  local f = model.figures(m, 3900, 60)
  eq("recipe change: one sample since", f.samples, 1)
  eq("recipe change: starved", f.starved, 1)
  model.crafts(db, 1, 4000, false)
  eq("recipe gone: afresh again", model.figures(m, 4000, 60).samples, 0)
  eq("state since: set at the change of state", m.since, 3900)
end

do
  eq("state_of: unknown status is other", model.state_of("something_new"), O)
  eq("state_of: a launching silo counts as blocked", model.state_of("launching_rocket"), B)
  eq("state_of: unplugged is down", model.state_of("not_plugged_in_electric_network"), D)
end

do
  -- The report runs, sorts the most starved first and keeps few-sample machines out of it.
  local db = machines(3)
  drive(db, 1, 0, 3600 * 5, function() return S end, function() return 0 end, 1, 0, 1)
  drive(db, 2, 0, 3600 * 5, function(t) return (t % 600 == 0) and S or W end, function() return 0 end, 1, 0, 1)
  model.sample(db, 3, 0, S)
  local text = report.text(db, 3600 * 5, 60, function() return "here" end, {})
  check("report: by kind", text:find("assembling%-machine%-3") ~= nil)
  local first = text:find("Most starved machines %(2 starved some of the time, with enough samples%)")
  check("report: two machines with enough samples", first ~= nil, text)
end

---------------------------------------------------------------------------
-- views: the Machines tab's list
---------------------------------------------------------------------------
do
  local views = require("stats/views")
  -- 700 machines on two surfaces: on surface 1, unit u starved u % 10 tenths of its samples;
  -- every fifth one makes plastic, the rest gears; units 1 to 3 only just added (few samples).
  local db = model.new(0)
  for u = 1, 700 do
    model.add(db, { unit = u, surface = u <= 600 and 1 or 2, name = u % 2 == 0 and "assembling-machine-3" or "assembling-machine-2" }, 0)
  end
  local now = 3600 * 10
  for u = 1, 700 do
    local starved = u % 10
    local n = u <= 3 and 5 or 100
    for k = 1, n do model.sample(db, u, now - (n - k) * 300, k <= starved * n / 10 and S or W) end
    model.crafts(db, u, now - 7200, u % 5 == 0 and "plastic-bar@normal" or "iron-gear-wheel@normal", 0, 1, 0, 1)
    model.crafts(db, u, now, u % 5 == 0 and "plastic-bar@normal" or "iron-gear-wheel@normal", 60, 1, 0, 1)
  end
  local function uses(recipe, ing)
    return (recipe == "plastic-bar" and (ing == "coal" or ing == "petroleum-gas")) or (recipe == "iron-gear-wheel" and ing == "iron-plate")
  end
  local function run(opts)
    local job = views.new_job(opts)
    local steps = 0
    repeat steps = steps + 1 until views.step(db, job, now, uses)
    local units, count, totals = views.finish(job)
    return units, count, totals, steps
  end
  local units, count, totals, steps = run({ surface = 1, minutes = 60, sort = "starved", descending = true })
  eq("views: surface filter", count, 600)
  eq("views: 50 rows shown", #units, views.MAX_ROWS)
  eq("views: only the surface's 600 walked, in steps of " .. views.STEP, steps, math.ceil(600 / views.STEP))
  local m1 = db.machines[units[1]]
  near("views: most starved first", model.figures(m1, now, 60).starved, 0.9, 1e-9)
  local few_last = true
  for i = 1, #units do if units[i] <= 3 then few_last = false end end
  check("views: few-sample machines not among the first rows", few_last)
  near("views: totals' starved share", totals.starved, 0.45, 0.02)
  local _, plastic = run({ surface = 1, minutes = 60, recipe = "plastic-bar", sort = "starved", descending = true })
  eq("views: recipe filter", plastic, 120)
  local _, coal = run({ surface = 1, minutes = 60, ingredient = "coal", sort = "starved", descending = true })
  eq("views: ingredient filter", coal, 120)
  local _, am2 = run({ surface = 1, minutes = 60, kind = "assembling-machine-2", sort = "machine" })
  eq("views: machine kind filter", am2, 300)
  local _, starved_now = run({ surface = 1, minutes = 60, now_state = S, sort = "starved", descending = true })
  -- The last sample is starved only where every sample was (none here): k <= starved*n/10 < n.
  eq("views: state-now filter", starved_now, 0)
  local _, working_now = run({ surface = 2, minutes = 60, now_state = W, sort = "starved" })
  eq("views: state-now filter, working", working_now, 100)
  local asc = run({ surface = 1, minutes = 60, sort = "starved", descending = false })
  near("views: ascending puts the least starved first", model.figures(db.machines[asc[1]], now, 60).starved, 0, 1e-9)
  near("views: totals' crafts per minute (30 each)", totals.crafts_per_min, 600 * 30, 10)
  local _, normal_q = run({ surface = 1, minutes = 60, quality = "normal", sort = "starved", descending = true })
  eq("views: quality filter, normal", normal_q, 600)
  local _, rare_q = run({ surface = 1, minutes = 60, quality = "rare", sort = "starved", descending = true })
  eq("views: quality filter, rare", rare_q, 0)
  -- Per-surface lists: kept on removal, and rebuilt for a db from before they existed.
  local s1 = model.surface_list(db, 1)
  eq("surface lists: 600 on surface 1", #s1, 600)
  model.remove(db, 5)
  model.remove(db, 650)
  local ok = #model.surface_list(db, 1) == 599 and #model.surface_list(db, 2) == 99
  for i, u in ipairs(model.surface_list(db, 1)) do if db.by_surface[1].pos[u] ~= i or u == 5 then ok = false end end
  check("surface lists: removal swaps the last in", ok)
  local saved = db.by_surface
  db.by_surface = nil
  model.ensure_surface_lists(db)
  eq("surface lists: rebuilt from the main list", #model.surface_list(db, 1) .. "/" .. #model.surface_list(db, 2), "599/99")
  db.by_surface = saved
  -- The best-rows buffer gives what a full sort of every machine would, for every key.
  for _, sort in ipairs(views.KEYS) do
    for _, desc in ipairs({ true, false }) do
      local got = run({ surface = 1, minutes = 60, sort = sort, descending = desc })
      local all = {}
      for u = 1, 700 do
        local m = db.machines[u]
        if m and m.surface == 1 then
          local f = model.figures(m, now, 60)
          local k
          if sort == "machine" then k = m.name elseif sort == "recipe" then k = m.recipe or ""
          elseif sort == "now" then k = now - (m.since or now) elseif sort == "crafts" then k = f.crafts_per_min or -1
          else k = f[sort] or -1 end
          all[#all + 1] = { u, k, f.enough and 1 or 0 }
        end
      end
      table.sort(all, function(a, b)
        if a[3] ~= b[3] then return a[3] > b[3] end
        if a[2] ~= b[2] then if desc then return a[2] > b[2] end return a[2] < b[2] end
        return a[1] < b[1]
      end)
      local same = #got == views.MAX_ROWS
      for i = 1, #got do if got[i] ~= all[i][1] then same = false end end
      check("views: best rows = full sort, " .. sort .. (desc and " desc" or " asc"), same)
    end
  end
end

---------------------------------------------------------------------------
-- views: the Items tab's consumers and makers
---------------------------------------------------------------------------
do
  local views = require("stats/views")
  -- Surface 1: units 1-10 make gears (2 plates each) at u crafts a minute; 11-12 smelt plates
  -- at 30 a minute with +50% productivity; 13 makes gears at rare quality; 14 makes plastic
  -- (petroleum gas 20 a craft); 15 is kovarex (40 U-235 in, 41 out, 40 ignored by
  -- productivity) at 1 a minute and +10%; 16 is on surface 2.
  local IO = {
    ["iron-gear-wheel"] = { ["item/iron-plate"] = { used = 2 }, ["item/iron-gear-wheel"] = { made = 1 } },
    ["iron-plate"] = { ["item/iron-ore"] = { used = 1 }, ["item/iron-plate"] = { made = 1 } },
    ["plastic-bar"] = { ["fluid/petroleum-gas"] = { used = 20 }, ["item/coal"] = { used = 1 }, ["item/plastic-bar"] = { made = 2 } },
    ["kovarex"] = { ["item/u235"] = { used = 40, made = 41, ignored = 40 }, ["item/u238"] = { used = 5 } },
  }
  local function io(name) return IO[name] or {} end
  local db = model.new(0)
  local now = 3600 * 10
  local function machine(u, surface, recipe, per_min, prod)
    model.add(db, { unit = u, surface = surface, name = "am" }, 0)
    for k = 1, 100 do model.sample(db, u, now - (100 - k) * 30, W) end
    local finished = per_min * (1 + prod) * 2   -- over the 2 minutes between the reads
    model.crafts(db, u, now - 7200, recipe, 0, 1, prod, 1)
    model.crafts(db, u, now, recipe, finished, 1, prod, 1)
  end
  for u = 1, 10 do machine(u, 1, "iron-gear-wheel@normal", u, 0) end
  machine(11, 1, "iron-plate@normal", 30, 0.5)
  machine(12, 1, "iron-plate@normal", 30, 0.5)
  machine(13, 1, "iron-gear-wheel@rare", 100, 0)
  machine(14, 1, "plastic-bar@normal", 6, 0)
  machine(15, 1, "kovarex@normal", 1, 0.1)
  machine(16, 2, "iron-gear-wheel@normal", 100, 0)
  local function rel(name, got, want) near(name, got, want, want * 1e-3) end
  local function run(item)
    local job = views.new_items_job({ surface = 1, minutes = 60, item = item })
    repeat until views.step_items(db, job, now, io)
    return views.finish_items(job)
  end
  local used, made = run({ type = "item", name = "iron-plate", quality = "normal" })
  eq("items: plate consumers (normal gears only, this surface)", used.count, 10)
  rel("items: plates used a minute (2 x 55)", used.rate, 110)
  eq("items: largest consumer first", used.rows[1][1], 10)
  rel("items: its rate", used.rows[1][2], 20)
  eq("items: plate makers", made.count, 2)
  rel("items: plates made, productivity's bonus included (2 x 30 x 1.5)", made.rate, 90)
  near("items: makers' working share", made.totals.working, 1, 1e-9)
  local rare = run({ type = "item", name = "iron-plate", quality = "rare" })
  eq("items: rare plates used by the rare gear machine", rare.count, 1)
  rel("items: its rate", rare.rate, 200)
  local gas = run({ type = "fluid", name = "petroleum-gas" })
  rel("items: fluids have no quality", gas.rate, 120)
  local u_used, u_made = run({ type = "item", name = "u235", quality = "normal" })
  rel("items: kovarex uses 40 a craft", u_used.rate, 40)
  -- 1 normal craft + 0.1 bonus: 41 + 0.1 x (41 - 40) = 41.1.
  rel("items: kovarex makes 41.1, productivity only on the extra one", u_made.rate, 41.1)
  local none_used, none_made = run({ type = "item", name = "copper-plate", quality = "normal" })
  eq("items: nothing uses copper", none_used.count + none_made.count, 0)
end

---------------------------------------------------------------------------
-- Crafts shared among buckets by time, and the performance shown (Dec 12, 2026)
---------------------------------------------------------------------------
do
  local B = ring.BUCKET
  local h = ring.new()
  ring.add_crafts_over(h, B - 1800, B + 1800, 20)   -- half before the boundary, half after
  local _, _, older = ring.window_packed(h, B - 1, 5)
  eq("split: half the crafts in the older bucket", older, 10)
  local _, _, both = ring.window_packed(h, B + 1800, 10)
  eq("split: none lost", both, 20)
  local h2 = ring.new()
  ring.add_crafts_over(h2, B - 1, B + 3599, 7)        -- one tick in the older bucket
  local _, _, o2 = ring.window_packed(h2, B - 1, 5)
  eq("split: whole crafts, rounded by ticks", o2, 0)
  local _, _, all2 = ring.window_packed(h2, B + 3599, 60)
  eq("split: the rest in the newer bucket", all2, 7)
  local h3 = ring.new()
  ring.add_crafts_over(h3, B - 10, 3 * B + 10, 1000)  -- across three boundaries
  local _, _, all3 = ring.window_packed(h3, 3 * B + 10, 60)
  eq("split: across several buckets, none lost", all3, 1000)
  local _, _, mid = ring.window_packed(h3, 2 * B - 1, 5)
  near("split: a whole bucket gets its share", mid, 1000 * B / (2 * B + 20), 1)

  -- A machine always working, crafts read once a minute at an awkward phase: a 10-minute
  -- window read at any time gives 100%, not +5% (the bug the perf check found in the user's save).
  local worst = 0
  for _, phase in ipairs({ 0, 777, 1800, 3000 }) do
    local db = machines(1)
    for t = 0, 2 * 3600 * 60 do
      if t % model.PERIOD == 0 then model.sample(db, 1, t, W) end
      if (t + phase) % model.CRAFTS_PERIOD == 0 then
        model.crafts(db, 1, t, "g@normal", math.floor(t / 60), 1, 0, 1)   -- 1 craft a second
      end
      if t > 3600 * 60 and t % 997 == 0 then
        local _, _, _, _, _, per_min, possible = model.quick(db.machines[1], t, 10)
        if per_min then worst = math.max(worst, math.abs(per_min / possible - 1)) end
      end
    end
  end
  check("split: a 10-minute window of a busy machine within 2% of 100%", worst < 0.02, worst)

  local shown, raw = model.performance(104, 100, 100, 200, 500)
  eq("shown: 104% within the margin shows 100%", shown, 1)
  near("shown: raw kept", raw, 1.04)
  eq("shown: well above shows 100%", (model.performance(150, 100, 700, 720)), 1)
  near("shown: clearly below shows as it is", (model.performance(80, 100, 700, 720)), 0.8)
  eq("shown: few working samples show nothing", (model.performance(80, 100, 5, 720)), nil)
  eq("shown: 97% over 10 working samples shows 100%", (model.performance(97, 100, 10, 100)), 1)
end

---------------------------------------------------------------------------
-- Memory: 10,000 machines with a full hour
---------------------------------------------------------------------------
do
  local db = machines(10000)
  for u = 1, 10000 do
    local m = db.machines[u]
    m.e = {}
    m.h = ring.new()
    m.recipe, m.state, m.since, m.last, m.pf, m.speed, m.prod, m.energy, m.crafts_since = "r@normal", 1, 0, 0, 0, 1, 0, 1, 0
  end
  -- Lua 5.2 on 64-bit: an array slot 16 bytes, a hash slot 40, a table about 56. The game
  -- stores more per value when saving; Railnet Health measured its serialized size in game.
  local numbers = 10000 * #db.machines[1].h
  local fields = 0
  for _ in pairs(db.machines[1]) do fields = fields + 1 end
  local bytes = numbers * 16 + 10000 * (fields * 40 + 2 * 56) + 10000 * (16 + 40)
  print(string.format("memory estimate: 10,000 machines with a full hour: %d ring numbers, %d fields each, about %.1f MB in Lua",
    numbers, fields, bytes / 1048576))
  check("memory: under 16 MB in Lua at 10,000 machines", bytes < 16 * 1048576, bytes)
end

print(string.format("data layer: %d passed, %d failed", passed, failed))
return failed
