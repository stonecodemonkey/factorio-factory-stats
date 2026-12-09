-- One machine's last hour, as a flat array of numbers (spec section 7, "Memory"). Pure Lua.
--
-- Twelve 5-minute buckets, FIELDS numbers each, in one dense array of 48 numbers:
--   [base + 1]  the bucket's number (tick // BUCKET), or -1 for a slot never used
--   [base + 2]  the samples of each state, packed 10 bits each (at most 85 per state)
--   [base + 3]  the ticks those samples stand for (the time since each one's previous sample)
--   [base + 4]  products_finished counted in the bucket (crafts, bonus crafts included)
-- A slot is reused when its bucket is an hour old, so the array never grows.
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

M.VERSION = 2   -- the packing; collect.lua converts older rings

M.BUCKET = 5 * 3600
M.SLOTS = 12
M.FIELDS = 4
M.STATES = 5
M.MAX_COUNT = 85
M.BITS = 1024

local floor, min, max = math.floor, math.min, math.max

-- 1024 ^ (state - 1)
local SHIFT = { 1, 1024, 1048576, 1073741824, 1099511627776 }
M.SHIFT = SHIFT

function M.new()
  local h = {}
  for i = 1, M.SLOTS * M.FIELDS do h[i] = 0 end
  for s = 0, M.SLOTS - 1 do h[s * M.FIELDS + 1] = -1 end
  return h
end

-- The base index of the bucket for tick, emptied first if it held an older bucket.
local function slot(h, tick)
  local n = floor(tick / M.BUCKET)
  local base = (n % M.SLOTS) * M.FIELDS
  if h[base + 1] ~= n then
    h[base + 1], h[base + 2], h[base + 3], h[base + 4] = n, 0, 0, 0
  end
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
  local packed = h[base + 2]
  if M.count(packed, state) < M.MAX_COUNT then
    h[base + 2] = packed + SHIFT[state]
    h[base + 3] = h[base + 3] + span
  end
end

function M.add_crafts(h, tick, n)
  local base = slot(h, tick)
  h[base + 4] = h[base + 4] + n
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
  plans.key, plans.plan = key, p
  return p
end

-- The window's packed counts (add up without carrying, see above), span and crafts.
function M.window_packed(h, now, minutes)
  local span, crafts, packed = 0, 0, 0
  if not h then return packed, span, crafts end
  local p = M.plan(now, minutes)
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
