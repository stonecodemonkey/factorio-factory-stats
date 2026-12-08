-- One machine's last hour, as a flat array of numbers (spec section 7, "Memory"). Pure Lua.
--
-- Twelve 5-minute buckets, FIELDS numbers each, in one dense array of 48 numbers:
--   [base + 1]  the bucket's number (tick // BUCKET), or -1 for a slot never used
--   [base + 2]  the samples of each state, packed 7 bits each (at most 127 per state)
--   [base + 3]  the ticks those samples stand for (the time since each one's previous sample)
--   [base + 4]  products_finished counted in the bucket (crafts, bonus crafts included)
-- A slot is reused when its bucket is an hour old, so the array never grows.
--
-- A window of N minutes is the current, partial bucket and enough whole ones before it to
-- cover N minutes, as in Railnet Health's ring: "the last 5 minutes" covers 5 to 10.
local M = {}

M.BUCKET = 5 * 3600
M.SLOTS = 12
M.FIELDS = 4
M.STATES = 5
M.MAX_COUNT = 127

local floor, min, max = math.floor, math.min, math.max

-- 128 ^ (state - 1)
local SHIFT = { 1, 128, 16384, 2097152, 268435456 }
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
  return floor(packed / SHIFT[state]) % 128
end

-- Adds one sample of state (1 to 5) standing for span ticks. A state already at 127 in the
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
function M.window(h, now, minutes)
  local counts = { 0, 0, 0, 0, 0 }
  local span, crafts = 0, 0
  if not h then return counts, span, crafts end
  local n = floor(now / M.BUCKET)
  for k = 0, M.buckets(minutes) - 1 do
    local base = ((n - k) % M.SLOTS) * M.FIELDS
    if h[base + 1] == n - k then
      local packed = h[base + 2]
      for s = 1, M.STATES do counts[s] = counts[s] + floor(packed / SHIFT[s]) % 128 end
      span = span + h[base + 3]
      crafts = crafts + h[base + 4]
    end
  end
  return counts, span, crafts
end

-- The ticks a window covers, never more than the time since `since`.
function M.covered(now, minutes, since)
  local span = (M.buckets(minutes) - 1) * M.BUCKET + now % M.BUCKET + 1
  if since then span = min(span, now - since + 1) end
  return max(span, 1)
end

return M
