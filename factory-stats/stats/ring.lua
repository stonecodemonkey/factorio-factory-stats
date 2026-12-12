-- One machine's last hour, as a flat array of numbers (spec section 7, "Memory"). Pure Lua.
--
-- Twelve 5-minute buckets, FIELDS numbers each, in one dense array of 48 numbers:
--   [base + 1]  the bucket's number (tick // BUCKET), or -1 for a slot never used
--   [base + 2]  the samples of each state, packed 10 bits each (at most 85 per state)
--   [base + 3]  the ticks those samples stand for (the time since each one's previous sample)
--   [base + 4]  products_finished counted in the bucket (crafts, bonus crafts included)
-- A slot is reused when its bucket is an hour old, so the array never grows.
--
-- After the buckets, the hour's running totals (VERSION 3, Dec 9, 2026):
--   [49] the packed counts of all twelve slots   [50] their ticks   [51] their crafts
--   [52] the newest bucket written (-1 for none)
-- Moving to a new bucket empties every slot it skips or reuses and takes it off the totals, so
-- the twelve slots always hold buckets newest - 11 to newest, and an hour's window whose
-- newest bucket is the current one is the totals, read in one go. In the user's save (Dec 9,
-- 2026) adding up the twelve buckets was most of a 3 µs per machine refresh.
--
-- A window of N minutes is the current, partial bucket and enough whole ones before it to
-- cover N minutes, as in Railnet Health's ring: "the last 5 minutes" covers 5 to 10.
--
-- 10 bits a state, at most 85 a bucket: twelve buckets' packed numbers add up without one
-- state's count carrying into the next (12 x 85 = 1,020 < 1,024), so a window is a sum of
-- packed numbers unpacked once. Five fields are 50 bits, exact in a double. The first format
-- (7 bits, unpacked per bucket) cost 3 µs per machine for an hour, most of a 57 ms window
-- refresh at 10,000 machines (measured outside the game, Dec 9, 2026). A bucket holds about
-- 60 samples at one per 5 s.
local M = {}

M.VERSION = 3   -- the format; collect.lua converts older rings (upgrade_v1, upgrade_sums)

M.BUCKET = 5 * 3600
M.SLOTS = 12
M.FIELDS = 4
M.STATES = 5
M.MAX_COUNT = 85
M.SIZE = 52
local SUM, SPAN, CRAFTS, NEWEST = 49, 50, 51, 52
M.BITS = 1024

local floor, min, max = math.floor, math.min, math.max

-- 1024 ^ (state - 1)
local SHIFT = { 1, 1024, 1048576, 1073741824, 1099511627776 }
M.SHIFT = SHIFT

function M.new()
  local h = {}
  for i = 1, M.SIZE do h[i] = 0 end
  for s = 0, M.SLOTS - 1 do h[s * M.FIELDS + 1] = -1 end
  h[NEWEST] = -1
  return h
end

-- Empties the slot for bucket b, taking its old contents off the totals.
local function take(h, b)
  local base = (b % M.SLOTS) * M.FIELDS
  if h[base + 1] ~= b then
    h[SUM] = h[SUM] - h[base + 2]
    h[SPAN] = h[SPAN] - h[base + 3]
    h[CRAFTS] = h[CRAFTS] - h[base + 4]
    h[base + 1], h[base + 2], h[base + 3], h[base + 4] = b, 0, 0, 0
  end
end

-- The base index of the bucket for tick, or nil for a tick older than the slots hold. Moving
-- on to a newer bucket empties the slots of every bucket from the last one written up to it.
local function slot(h, tick)
  local n = floor(tick / M.BUCKET)
  local newest = h[NEWEST]
  if n > newest then
    if n - newest >= M.SLOTS then
      for b = n - M.SLOTS + 1, n do take(h, b) end
      h[SUM], h[SPAN], h[CRAFTS] = 0, 0, 0
    else
      for b = newest + 1, n do take(h, b) end
    end
    h[NEWEST] = n
  end
  local base = (n % M.SLOTS) * M.FIELDS
  if h[base + 1] ~= n then return nil end
  return base
end

-- The count of one state in a packed number.
function M.count(packed, state)
  return floor(packed / SHIFT[state]) % 1024
end

-- The five counts of a packed number, as five values.
local function unpack5(p)
  local c1 = p % 1024
  p = (p - c1) / 1024
  local c2 = p % 1024
  p = (p - c2) / 1024
  local c3 = p % 1024
  p = (p - c3) / 1024
  local c4 = p % 1024
  return c1, c2, c3, c4, (p - c4) / 1024
end
M.unpack5 = unpack5

-- A ring in the first format (7 bits a state) converted in place.
function M.upgrade_v1(h)
  for base = 0, M.SLOTS * M.FIELDS - 1, M.FIELDS do
    local old = h[base + 2]
    local new = 0
    for s = 1, M.STATES do
      local c = floor(old / 128 ^ (s - 1)) % 128
      new = new + math.min(c, M.MAX_COUNT) * SHIFT[s]
    end
    h[base + 2] = new
  end
end

-- Adds one sample of state (1 to 5) standing for span ticks. A state already at 85 in the
-- bucket isn't counted again (it can't happen at one sample per machine per 5 s).
function M.add_sample(h, tick, state, span)
  local base = slot(h, tick)
  if not base then return end
  local packed = h[base + 2]
  if M.count(packed, state) < M.MAX_COUNT then
    h[base + 2] = packed + SHIFT[state]
    h[base + 3] = h[base + 3] + span
    h[SUM] = h[SUM] + SHIFT[state]
    h[SPAN] = h[SPAN] + span
  end
end

function M.add_crafts(h, tick, n)
  local base = slot(h, tick)
  if not base then return end
  h[base + 4] = h[base + 4] + n
  h[CRAFTS] = h[CRAFTS] + n
end

-- Adds n crafts made between two reads, ticks from (exclusive) and to (inclusive), sharing them
-- among the buckets in that time by their ticks, in whole crafts (so the running totals stay
-- exact). Putting all of a read's crafts in the bucket of the read put up to a minute of
-- earlier crafts in a window's oldest bucket: about +5% performance on a 10-minute window,
-- measured in the user's save (Dec 12, 2026, /fstats-data perf).
function M.add_crafts_over(h, from, to, n)
  if n <= 0 then return end
  if not from or from >= to then return M.add_crafts(h, to, n) end
  local B = M.BUCKET
  local b = floor((from + 1) / B)
  local last = floor(to / B)
  local total, done, given = to - from, 0, 0
  while b < last do
    -- Ticks from+1 .. to in bucket b, as a running total so rounding never loses a craft.
    done = done + min((b + 1) * B - 1, to) - max(b * B, from + 1) + 1
    local share = floor(n * done / total + 0.5) - given
    if share > 0 then
      M.add_crafts(h, b * B, share)
      given = given + share
    end
    b = b + 1
  end
  M.add_crafts(h, to, n - given)
end

-- A ring of 48 numbers (VERSION 1 or 2, after upgrade_v1) given its totals: slots older than
-- the newest bucket's hour are emptied first.
function M.upgrade_sums(h)
  local newest = -1
  for base = 0, M.SLOTS * M.FIELDS - 1, M.FIELDS do newest = max(newest, h[base + 1]) end
  local sum, span, crafts = 0, 0, 0
  for base = 0, M.SLOTS * M.FIELDS - 1, M.FIELDS do
    if h[base + 1] < 0 or h[base + 1] <= newest - M.SLOTS then
      h[base + 1], h[base + 2], h[base + 3], h[base + 4] = -1, 0, 0, 0
    end
    sum, span, crafts = sum + h[base + 2], span + h[base + 3], crafts + h[base + 4]
  end
  h[SUM], h[SPAN], h[CRAFTS], h[NEWEST] = sum, span, crafts, newest
end

function M.buckets(minutes)
  return min(M.SLOTS, math.ceil(minutes * 3600 / M.BUCKET) + 1)
end

-- Sums over a window: the samples of each state (a table of 5), the ticks they stand for,
-- and the crafts.
-- What a window needs that is the same for every machine: its buckets' numbers and slots, as
-- { id1, base1, id2, base2, ... }, and the ticks it covers. A job works it out once.
local plans = {}
function M.plan(now, minutes)
  local key = now * 100 + minutes
  local p = plans.key == key and plans.plan
  if p then return p end
  p = {}
  local n = floor(now / M.BUCKET)
  for k = 0, M.buckets(minutes) - 1 do
    p[#p + 1] = n - k
    p[#p + 1] = ((n - k) % M.SLOTS) * M.FIELDS
  end
  p.full = (M.buckets(minutes) - 1) * M.BUCKET + now % M.BUCKET + 1
  p.all = M.buckets(minutes) == M.SLOTS
  plans.key, plans.plan = key, p
  return p
end

-- The window's packed counts (add up without carrying, see above), span and crafts. An hour
-- whose newest bucket is the current one is the running totals; anything else adds up its
-- buckets.
function M.window_packed(h, now, minutes)
  if not h then return 0, 0, 0 end
  local p = M.plan(now, minutes)
  if p.all and h[NEWEST] == p[1] then return h[SUM], h[SPAN], h[CRAFTS] end
  return M.window_loop(h, p)
end

function M.window_loop(h, p)
  local span, crafts, packed = 0, 0, 0
  for i = 1, #p, 2 do
    local base = p[i + 1]
    if h[base + 1] == p[i] then
      packed = packed + h[base + 2]
      span = span + h[base + 3]
      crafts = crafts + h[base + 4]
    end
  end
  return packed, span, crafts
end

function M.window(h, now, minutes)
  local span, crafts, packed = 0, 0, 0
  if not h then return { 0, 0, 0, 0, 0 }, span, crafts end
  local n = floor(now / M.BUCKET)
  for k = 0, M.buckets(minutes) - 1 do
    local base = ((n - k) % M.SLOTS) * M.FIELDS
    if h[base + 1] == n - k then
      packed = packed + h[base + 2]
      span = span + h[base + 3]
      crafts = crafts + h[base + 4]
    end
  end
  return { unpack5(packed) }, span, crafts
end

-- The ticks a window covers, never more than the time since `since`.
function M.covered(now, minutes, since)
  local span = M.plan(now, minutes).full
  if since then span = min(span, now - since + 1) end
  return max(span, 1)
end

return M
