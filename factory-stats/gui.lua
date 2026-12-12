-- The Factory Stats window (spec section 6). Milestone 2: the window and the Machines tab.
-- Read-only: Show opens remote view, Info reads one machine; nothing in the world changes.
--
-- The list is worked out as a job over several ticks (stats/views.lua), so a surface with
-- thousands of machines costs a little a tick, not a lot in one. The job and each player's
-- choices live in storage.gui, so every multiplayer client does the same work.
local collect = require("stats/collect")
local model = require("stats/model")
local views = require("stats/views")

local M = {}

local WINDOW = "fs_window"
M.SHORTCUT = "factory-stats-toggle"
local REFRESH = 300            -- ticks between two refreshes of an open window (5 s)
local COLUMNS = 7
local BAR_WIDTH = 150
local SHOW_ZOOM = 0.5

local COLOR = {
  working = { 0.35, 0.75, 0.35 },
  starved = { 0.95, 0.35, 0.25 },   -- the alarm colour
  blocked = { 0.55, 0.62, 0.75 },   -- neutral: blocked is normal in a good factory (spec 6.1)
  other = { 0.45, 0.45, 0.45 },
  grey = { 0.6, 0.6, 0.6 },
  short = { 1, 0.4, 0.3 },
}
local STATE_KEYS = { "working", "starved", "blocked", "down", "other" }

---------------------------------------------------------------------------
-- Per-player state
---------------------------------------------------------------------------
local function state(player)
  storage.gui = storage.gui or {}
  local st = storage.gui[player.index]
  if not st then
    st = { surface = player.surface.index, minutes = 60, sort = "starved", desc = true }
    storage.gui[player.index] = st
  end
  return st
end

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------
local function pct(x)
  if not x then return "–" end
  return string.format("%d%%", math.floor(x * 100 + 0.5))
end

-- A whole number with thousands separators: 87818 -> "87,818".
local function int(n)
  local s = string.format("%d", math.floor(n + 0.5))
  local sign, digits = s:match("^(-?)(%d+)$")
  return sign .. digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end

local function rate(x)
  if not x then return "–" end
  if x >= 100 then return int(x) end
  if x >= 10 then return string.format("%.1f", x) end
  return string.format("%.2f", x)
end

local function duration(ticks)
  local s = math.floor(ticks / 60)
  if s < 60 then return s .. " s" end
  if s < 3600 then return math.floor(s / 60) .. " min" end
  return string.format("%.1f h", s / 3600)
end

local function split(key)
  if not key then return nil end
  return key:match("^(.-)@(.*)$")
end

local function recipe_text(key)
  local name, quality = split(key)
  if not name then return { "fs.no-recipe" } end
  local proto = prototypes.recipe[name]
  local icon = quality == "normal" and ("[recipe=" .. name .. "] ") or ("[recipe=" .. name .. ",quality=" .. quality .. "] ")
  return { "", icon, proto and proto.localised_name or name }
end

local function label(parent, caption, style)
  return parent.add({ type = "label", caption = caption, style = style })
end

---------------------------------------------------------------------------
-- The job: filters to views.lua options
---------------------------------------------------------------------------
-- recipe name -> { [ingredient name] = true }, outside storage: prototypes don't change in a game.
local uses_cache = {}
local function uses(recipe, ingredient)
  local set = uses_cache[recipe]
  if not set then
    set = {}
    local p = prototypes.recipe[recipe]
    if p then for _, ing in pairs(p.ingredients) do set[ing.name] = true end end
    uses_cache[recipe] = set
  end
  return set[ingredient] or false
end

local function start_job(player, tick)
  local st = state(player)
  st.next_refresh = tick + REFRESH
  st.pending = nil
  if st.tab == "items" then
    if not st.item then
      st.job = nil
      return
    end
    st.job = views.new_items_job({ surface = st.surface, minutes = st.minutes, item = st.item })
  else
    st.job = views.new_job({
      surface = st.surface, minutes = st.minutes, now_state = st.now_state, kind = st.kind,
      recipe = st.recipe, ingredient = st.ingredient and st.ingredient.name, quality = st.quality,
      sort = st.sort, descending = st.desc,
    })
  end
  st.job.now = tick
end

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------
-- A small icon button, the same height as a line of text.
local function icon_button(parent, name, sprite, tooltip, tags)
  return parent.add({ type = "sprite-button", name = name, sprite = sprite, tooltip = tooltip, tags = tags,
    style = "mini_button_aligned_to_text_vertically" })
end

local HEADS = {
  { key = "machine", caption = { "fs.col-machine" } },
  { key = "recipe", caption = { "fs.col-recipe" } },
  { key = "now", caption = { "fs.col-now" } },
  { key = "availability", caption = { "fs.col-availability" } },
  { bar = true },
  { key = "performance", caption = { "fs.col-performance" } },
  { key = "crafts", caption = { "fs.col-crafts" } },
}

local function head_label(parent, st, key, caption, tooltip)
  local arrow = st.sort == key and (st.desc and " ▼" or " ▲") or ""
  local l = parent.add({ type = "label", caption = { "", caption, arrow }, style = "bold_label",
    tooltip = { "", tooltip or { "fs.tip-" .. key }, "\n", { "fs.sort-tooltip" } }, tags = { fs = "sort", key = key } })
  return l
end

local function add_heads(t, st)
  for _, h in ipairs(HEADS) do
    if h.bar then
      local f = t.add({ type = "flow", direction = "horizontal" })
      f.style.horizontal_spacing = 6
      for _, key in ipairs({ "working", "starved", "blocked" }) do
        local l = head_label(f, st, key, { "fs.col-" .. key })
        l.style.font_color = COLOR[key]
      end
    else
      head_label(t, st, h.key, h.caption)
    end
  end
end

-- The cells of one row, made empty; fill_row sets them.
local function add_row(t)
  local cell = t.add({ type = "flow", direction = "horizontal" })
  cell.style.vertical_align = "center"
  -- Buttons first, so they line up whatever the name's length (a mini button is too narrow
  -- for a caption: "Info" showed as "I.", in game Dec 12, 2026).
  icon_button(cell, "fs_show", "utility/search", { "fs.show-tooltip" })
  icon_button(cell, "fs_info_button", "utility/list_view", { "fs.info-tooltip" })
  cell.add({ type = "label", name = "fs_name" }).style.minimal_width = 170
  t.add({ type = "label" }).style.minimal_width = 160
  t.add({ type = "label" }).style.minimal_width = 110
  t.add({ type = "label" })
  local bar = t.add({ type = "flow", direction = "horizontal" })
  bar.style.horizontal_spacing = 0
  bar.style.width = BAR_WIDTH
  bar.style.vertical_align = "center"
  for _, key in ipairs({ "working", "starved", "blocked", "other" }) do
    -- The parts ignore the mouse, so the bar's own tooltip shows: one write a refresh, not five.
    local p = bar.add({ type = "progressbar", name = "fs_" .. key, value = 1, ignored_by_interaction = true })
    p.style.color = COLOR[key]
    p.style.bar_width = 12
    p.style.width = 0
    p.visible = false
  end
  t.add({ type = "label" })
  t.add({ type = "label" })
end

-- Each share's part of the bar; the parts never add up to more than BAR_WIDTH. rc, if given,
-- remembers what the bar shows, and only what changed is written (tip_key stands for the
-- tooltip's text).
local function set_bar(bar, f, tooltip, rc, tip_key)
  local used = 0
  for _, key in ipairs({ "working", "starved", "blocked", "other" }) do
    local w = math.min(math.floor((f[key] or 0) * BAR_WIDTH + 0.5), BAR_WIDTH - used)
    used = used + w
    if not rc or rc[key] ~= w then
      local p = bar["fs_" .. key]
      p.visible = w > 0
      p.style.width = w
      if rc then rc[key] = w end
    end
  end
  if not rc or rc.tip ~= tip_key then
    bar.tooltip = tooltip or ""
    if rc then rc.tip = tip_key end
  end
end

local function machine_caption(m)
  local proto = prototypes.entity[m.name]
  return { "", "[entity=" .. m.name .. "] ", proto and proto.localised_name or m.name,
    string.format(" (%d, %d)", math.floor(m.e.position.x), math.floor(m.e.position.y)) }
end

-- The performance cell's tooltip: the raw figure and its likely range (model.performance).
local function perf_tooltip(f)
  local raw, sigma = f.performance_raw, f.performance_sigma
  if not raw then return "" end
  if not f.performance then return { "fs.perf-few", pct(raw), tostring(f.counts[1]) } end
  return { "fs.perf-tooltip", pct(raw), pct(math.max(0, raw * (1 - 2 * sigma))), pct(raw * (1 + 2 * sigma)) }
end

local function bar_tooltip(f)
  return { "fs.bar-tooltip", pct(f.working), pct(f.starved), pct(f.blocked), pct(f.other), pct(f.down), tostring(f.samples) }
end

-- One row. rc remembers what the row shows; only what changed is written (the redraw cost
-- about 2 ms for 50 rows in the user's save, Dec 9, 2026, writing every cell every time).
local WHITE = { 1, 1, 1 }
local function fill_row(cells, i, unit, db, now, minutes, rc)
  local base = (i - 1) * COLUMNS
  local first = cells[base + 1]
  local m = db.machines[unit]
  local valid = m and m.e and m.e.valid
  if rc.unit ~= unit or rc.valid ~= valid then
    for k in pairs(rc) do rc[k] = nil end
    rc.unit, rc.valid = unit, valid
    first.fs_show.tags = { fs = "show", unit = unit }
    first.fs_info_button.tags = { fs = "info", unit = unit }
    first.fs_name.caption = valid and machine_caption(m) or { "fs.gone" }
  end
  if not valid then
    for c = 2, COLUMNS do if cells[base + c].type == "label" then cells[base + c].caption = "" end end
    cells[base + 6].tooltip = ""
    set_bar(cells[base + 5], {}, nil, rc, "")
    return
  end
  local f = model.figures(m, now, minutes)
  local grey = not f.enough
  local recipe = tostring(m.recipe)
  if rc.recipe ~= recipe then
    cells[base + 2].caption = m.recipe == nil and { "fs.not-read-yet" } or recipe_text(m.recipe or nil)
    rc.recipe = recipe
  end
  local s = m.state and STATE_KEYS[m.state]
  local now_text = s and (s .. " " .. duration(now - (m.since or now))) or ""
  if rc.now ~= now_text then
    local now_cell = cells[base + 3]
    now_cell.caption = s and { "", { "fs.state-" .. s }, " ", duration(now - (m.since or now)) } or { "fs.not-sampled" }
    now_cell.style.font_color = s and (COLOR[s] or COLOR.grey) or COLOR.grey
    rc.now = now_text
  end
  local avail, perf, crafts = pct(f.availability), pct(f.performance), rate(f.crafts_per_min)
  if rc.avail ~= avail then cells[base + 4].caption = avail rc.avail = avail end
  if rc.perf ~= perf then cells[base + 6].caption = perf rc.perf = perf end
  local ptip = f.performance_raw and (pct(f.performance_raw) .. pct(f.performance_sigma)) or ""
  if rc.ptip ~= ptip then cells[base + 6].tooltip = perf_tooltip(f) rc.ptip = ptip end
  if rc.crafts ~= crafts then cells[base + 7].caption = crafts rc.crafts = crafts end
  if rc.grey ~= grey then
    for _, c in ipairs({ 4, 6, 7 }) do cells[base + c].style.font_color = grey and COLOR.grey or WHITE end
    if not grey then cells[base + 4].tooltip = "" end
    rc.grey = grey
  end
  if grey then cells[base + 4].tooltip = { "fs.few-samples", tostring(f.samples) } end
  set_bar(cells[base + 5], f, bar_tooltip(f), rc,
    table.concat({ pct(f.working), pct(f.starved), pct(f.blocked), pct(f.other), pct(f.down), f.samples }, "|"))
end

-- The table updates in place when it has the same number of rows (so the scroll position stays);
-- otherwise it is built again.
local function render_table(player, st, body)
  local res = st.result
  if not res then return end
  local db = collect.db()
  local now = res.now
  local t = body.fs_table
  local rows = #res.units
  local all = t and t.valid and t.children
  if not (all and #all == COLUMNS * (rows + 1) and t.tags.sort == st.sort .. tostring(st.desc)) then
    if t and t.valid then t.destroy() end
    st.rc = {}
    t = body.add({ type = "table", name = "fs_table", column_count = COLUMNS, draw_horizontal_line_after_headers = true,
      tags = { sort = st.sort .. tostring(st.desc) } })
    t.style.horizontal_spacing = 14
    add_heads(t, st)
    for _ = 1, rows do add_row(t) end
    all = t.children
  end
  local cells = {}
  for i = COLUMNS + 1, #all do cells[#cells + 1] = all[i] end
  st.rc = st.rc or {}
  for i, unit in ipairs(res.units) do
    st.rc[i] = st.rc[i] or {}
    fill_row(cells, i, unit, db, now, st.minutes, st.rc[i])
  end
end

local function render_totals(st, body)
  local res = st.result
  local l = body.fs_totals
  if not res then
    l.caption = { "fs.working-out" }
    return
  end
  local f = res.totals
  if res.count == 0 then
    l.caption = { "fs.none" }
  else
    l.caption = { "fs.totals", tostring(res.count), tostring(#res.units), pct(f.availability), pct(f.working), pct(f.starved),
      pct(f.blocked), pct(f.performance), rate(f.crafts_per_min) }
  end
  -- Spec section 7: above the cap each machine is sampled less often, and the window says so.
  local n, cap = #collect.db().list, collect.cap()
  if n > cap * model.PERIOD then
    l.caption = { "", l.caption, "\n", { "fs.sampling-slower", tostring(n), string.format("%.1f", n / cap / 60), tostring(cap) } }
  end
end

---------------------------------------------------------------------------
-- The Items tab (spec section 6.2): consumers, makers and logistics for one item or fluid
---------------------------------------------------------------------------
local ITEM_COLUMNS = 5

local function item_icon(item)
  if item.type == "fluid" then return "[fluid=" .. item.name .. "]" end
  if (item.quality or "normal") == "normal" then return "[item=" .. item.name .. "]" end
  return "[item=" .. item.name .. ",quality=" .. item.quality .. "]"
end

local function item_caption(item)
  local p = item.type == "fluid" and prototypes.fluid[item.name] or prototypes.item[item.name]
  return { "", item_icon(item), " ", p and p.localised_name or item.name }
end

local function add_item_row(t)
  local cell = t.add({ type = "flow", direction = "horizontal" })
  cell.style.vertical_align = "center"
  -- Buttons first, so they line up whatever the name's length (a mini button is too narrow
  -- for a caption: "Info" showed as "I.", in game Dec 12, 2026).
  icon_button(cell, "fs_show", "utility/search", { "fs.show-tooltip" })
  icon_button(cell, "fs_info_button", "utility/list_view", { "fs.info-tooltip" })
  cell.add({ type = "label", name = "fs_name" }).style.minimal_width = 170
  t.add({ type = "label" }).style.minimal_width = 160
  t.add({ type = "label" }).style.minimal_width = 70
  t.add({ type = "label" }).style.minimal_width = 50
  local bar = t.add({ type = "flow", direction = "horizontal" })
  bar.style.horizontal_spacing = 0
  bar.style.width = BAR_WIDTH
  bar.style.vertical_align = "center"
  for _, key in ipairs({ "working", "starved", "blocked", "other" }) do
    -- The parts ignore the mouse, so the bar's own tooltip shows: one write a refresh, not five.
    local p = bar.add({ type = "progressbar", name = "fs_" .. key, value = 1, ignored_by_interaction = true })
    p.style.color = COLOR[key]
    p.style.bar_width = 12
    p.style.width = 0
    p.visible = false
  end
end

-- One side's table (consumers or makers), updated in place while its row count stays.
local function render_side(parent, name, side, rate_key, db, now, minutes)
  local t = parent[name]
  local rows = #side.rows
  if not (t and t.valid and #t.children == ITEM_COLUMNS * (rows + 1)) then
    if t and t.valid then t.destroy() end
    t = parent.add({ type = "table", name = name, column_count = ITEM_COLUMNS, draw_horizontal_line_after_headers = true })
    t.style.horizontal_spacing = 14
    label(t, { "fs.col-machine" }, "bold_label")
    label(t, { "fs.col-recipe" }, "bold_label")
    label(t, { rate_key }, "bold_label").tooltip = { rate_key .. "-tooltip" }
    label(t, { "fs.col-share" }, "bold_label").tooltip = { "fs.col-share-tooltip" }
    local f = t.add({ type = "flow", direction = "horizontal" })
    f.style.horizontal_spacing = 6
    for _, key in ipairs({ "working", "starved", "blocked" }) do
      label(f, { "fs.col-" .. key }, "bold_label").style.font_color = COLOR[key]
    end
    for _ = 1, rows do add_item_row(t) end
  end
  local all = t.children
  for i, row in ipairs(side.rows) do
    local base = i * ITEM_COLUMNS
    local unit, r = row[1], row[2]
    local first = all[base + 1]
    first.fs_show.tags = { fs = "show", unit = unit }
    first.fs_info_button.tags = { fs = "info", unit = unit }
    local m = db.machines[unit]
    if m and m.e and m.e.valid then
      first.fs_name.caption = machine_caption(m)
      all[base + 2].caption = recipe_text(m.recipe or nil)
      local f = model.figures(m, now, minutes)
      local grey = not f.enough
      all[base + 3].caption = rate(r)
      all[base + 4].caption = side.rate > 0 and pct(r / side.rate) or "–"
      for c = 3, 4 do all[base + c].style.font_color = grey and COLOR.grey or { 1, 1, 1 } end
      all[base + 3].tooltip = grey and { "fs.few-samples", tostring(f.samples) } or ""
      set_bar(all[base + 5], f, bar_tooltip(f))
    else
      first.fs_name.caption = { "fs.gone" }
      for c = 2, 4 do all[base + c].caption = "" end
      set_bar(all[base + 5], {}, nil)
    end
  end
end

-- Logistics, for items only (spec 6.2): each of the force's networks on the surface that holds
-- or requests the item. Read once per refresh while the Items tab is open.
local function same_quality(q, want)
  return q == nil or (type(q) == "string" and q or q.name) == want
end

-- cache (optional, kept in the player's window state, so in storage): the chests that request
-- the item, found again every CHEST_REFRESH ticks or for another item; between, a read
-- touches only them. In the user's save (Dec 9, 2026) reading all 2,069 requester points on
-- the surface cost 5 ms every refresh.
local CHEST_REFRESH = 3600

local function find_chests(nets, name, quality)
  local chests = {}
  for _, net in pairs(nets) do
    local id = net.network_id
    for _, e in pairs(net.requesters) do
      if e.type == "logistic-container" then
        local point = e.get_logistic_point(defines.logistic_member_index.logistic_container)
        if point and (point.mode == defines.logistic_mode.requester or point.mode == defines.logistic_mode.buffer) then
          for _, f in pairs(point.filters or {}) do
            if f.name == name and same_quality(f.quality, quality) and (f.count or 0) > 0 then
              chests[#chests + 1] = { e = e, net = id }
              break
            end
          end
        end
      end
    end
  end
  return chests
end

function M.read_logistics(force, surface_index, item, from, cache, tick)
  if not (item and item.type == "item") then return nil end
  local surface = game.surfaces[surface_index]
  if not surface then return {} end
  local quality = item.quality or "normal"
  local want = { name = item.name, quality = quality }
  local first_id
  local m = from and collect.db().machines[from]
  if m and m.e and m.e.valid and m.e.surface.index == surface_index then
    local net = surface.find_logistic_network_by_position(m.e.position, m.e.force)
    first_id = net and net.network_id
  end
  local nets = force.logistic_networks[surface.name] or {}
  local key = surface_index .. "|" .. item.name .. "|" .. quality
  local chests
  if cache and cache.key == key and tick and tick < (cache.until_tick or 0) then
    chests = cache.chests
  else
    chests = find_chests(nets, item.name, quality)
    if cache then
      cache.key, cache.until_tick, cache.chests = key, (tick or 0) + CHEST_REFRESH, chests
    end
  end
  local by_id, out = {}, {}
  for _, net in pairs(nets) do
    local row = { id = net.network_id, available = net.get_item_count(want), flight = 0, requested = 0, chests = 0 }
    local cell = net.cells[1]
    local owner = cell and cell.owner
    if owner and owner.valid then row.x, row.y = owner.position.x, owner.position.y end
    row.mine = row.id == first_id
    by_id[row.id] = row
  end
  for _, c in ipairs(chests) do
    local e = c.e
    local row = e.valid and by_id[c.net]
    if row then
      local point = e.get_logistic_point(defines.logistic_member_index.logistic_container)
      if point then
        local asked = 0
        for _, f in pairs(point.filters or {}) do
          if f.name == item.name and same_quality(f.quality, quality) and (f.count or 0) > 0 then asked = asked + f.count end
        end
        if asked > 0 then
          row.requested = row.requested + asked
          row.chests = row.chests + 1
        end
        for _, d in pairs(point.targeted_items_deliver or {}) do
          if d.name == item.name and same_quality(d.quality, quality) then row.flight = row.flight + d.count end
        end
      end
    end
  end
  for _, row in pairs(by_id) do
    if row.available > 0 or row.requested > 0 or row.flight > 0 or row.mine then out[#out + 1] = row end
  end
  table.sort(out, function(a, b)
    if a.mine ~= b.mine then return a.mine end
    if a.requested ~= b.requested then return a.requested > b.requested end
    if a.available ~= b.available then return a.available > b.available end
    return a.id < b.id
  end)
  return out
end

local function render_logistics(parent, st)
  local old = parent.fs_logistics
  if old and old.valid then old.destroy() end
  local rows = st.logistics
  if not rows then return end
  local flow = parent.add({ type = "flow", name = "fs_logistics", direction = "vertical" })
  label(flow, { "fs.logistics-head" }, "caption_label")
  if #rows == 0 then
    label(flow, { "fs.logistics-none" })
    return
  end
  local t = flow.add({ type = "table", column_count = 5, draw_horizontal_line_after_headers = true })
  t.style.horizontal_spacing = 16
  for _, h in ipairs({ "network", "available", "flight", "requested", "chests" }) do
    label(t, { "fs.logi-" .. h }, "bold_label").tooltip = { "fs.logi-" .. h .. "-tooltip" }
  end
  for _, r in ipairs(rows) do
    local cell = t.add({ type = "flow", direction = "horizontal" })
    cell.style.vertical_align = "center"
    label(cell, r.mine and { "fs.logi-this-machine", tostring(r.id) } or { "fs.logi-id", tostring(r.id) })
    if r.x then
      icon_button(cell, nil, "utility/search", { "fs.logi-show-tooltip" }, { fs = "show-at", x = r.x, y = r.y, surface = st.surface })
    end
    -- The network's count is net of items already promised to robots, so it can go below 0: none free.
    label(t, int(math.max(0, r.available)))
    label(t, int(r.flight))
    label(t, int(r.requested))
    label(t, int(r.chests))
  end
end

local function render_items(player, st, body)
  local l = body.fs_totals
  if not st.item then
    l.caption = { "fs.items-pick" }
    return
  end
  local res = st.items_result
  if not res then
    l.caption = { "", item_caption(st.item), "  ", { "fs.working-out" } }
    return
  end
  l.caption = { "fs.items-summary", item_caption(st.item), rate(res.used.rate), tostring(res.used.count), rate(res.made.rate),
    tostring(res.made.count) }
  -- One flow per section, made once, so a table built again stays in its place.
  local box = body.fs_items
  if not (box and box.valid) then
    box = body.add({ type = "flow", name = "fs_items", direction = "vertical" })
    box.style.vertical_spacing = 12
    for _, name in ipairs({ "fs_used_box", "fs_made_box", "fs_logistics_box" }) do
      local f = box.add({ type = "flow", name = name, direction = "vertical" })
      f.style.vertical_spacing = 4
      if name ~= "fs_logistics_box" then f.add({ type = "label", name = "fs_head", style = "caption_label" }) end
    end
  end
  local db = collect.db()
  box.fs_used_box.fs_head.caption = { "fs.items-used-head", tostring(res.used.count), rate(res.used.rate), tostring(#res.used.rows) }
  render_side(box.fs_used_box, "fs_side", res.used, "fs.col-used", db, res.now, st.minutes)
  box.fs_made_box.fs_head.caption = { "fs.items-made-head", tostring(res.made.count), rate(res.made.rate), tostring(#res.made.rows) }
  render_side(box.fs_made_box, "fs_side", res.made, "fs.col-made", db, res.now, st.minutes)
  render_logistics(box.fs_logistics_box, st)
end

---------------------------------------------------------------------------
-- Info: one machine, read live when asked (spec section 5.4: the missing ingredient is never
-- polled)
---------------------------------------------------------------------------
local status_names
local function status_name(status)
  if not status_names then
    status_names = {}
    for k, v in pairs(defines.entity_status) do status_names[v] = k end
  end
  return status_names[status]
end

local function held_items(e, name, quality)
  local inv = e.get_inventory(defines.inventory.crafter_input)
  if not inv then return 0 end
  local ok, n = pcall(function() return inv.get_item_count({ name = name, quality = quality }) end)
  if ok then return n end
  return inv.get_item_count(name)
end

local function held_fluids(e)
  local out = {}
  for i = 1, e.fluids_count or 0 do
    local p = e.get_fluid_box_prototype(i)
    -- A box can have several prototypes (a table); any of them taking input counts.
    local input = false
    if p then
      if p.object_name then input = p.production_type ~= "output"
      else for _, q in pairs(p) do input = input or q.production_type ~= "output" end end
    end
    local fl = e.get_fluid(i)
    if input and fl then out[fl.name] = (out[fl.name] or 0) + fl.amount end
  end
  return out
end

local function render_info(player, st, body)
  local old = body.fs_info
  if old and old.valid then old.destroy() end
  if not st.selected then return end
  local frame = body.add({ type = "frame", name = "fs_info", style = "bordered_frame", direction = "vertical", index = 2 })
  frame.style.horizontally_stretchable = true
  local top = frame.add({ type = "flow", direction = "horizontal" })
  top.style.vertical_align = "center"
  local db = collect.db()
  local m = db.machines[st.selected]
  local e = m and m.e
  if not (e and e.valid) then
    label(top, { "fs.gone" })
    top.add({ type = "button", caption = { "fs.info-close" }, tags = { fs = "info-close" } })
    return
  end
  local proto = prototypes.entity[e.name]
  local status = status_name(e.status)
  local state = status and STATE_KEYS[model.state_of(status)] or "other"
  label(top, { "", "[entity=" .. e.name .. "] ", proto and proto.localised_name or e.name,
    string.format(" (%d, %d)  ", math.floor(e.position.x), math.floor(e.position.y)) }, "bold_label")
  local sl = label(top, { "", { "fs.state-" .. state }, ": ", status and { "?", { "entity-status." .. status:gsub("_", "-") }, status } or "?" })
  sl.style.font_color = COLOR[state] or COLOR.grey
  local gap = top.add({ type = "empty-widget" })
  gap.style.horizontally_stretchable = true
  top.add({ type = "button", caption = { "fs.show" }, tooltip = { "fs.show-tooltip" }, tags = { fs = "show", unit = st.selected } })
  top.add({ type = "button", caption = { "fs.info-close" }, tags = { fs = "info-close" } })

  local name, quality, recipe = collect.recipe_of(e)
  if not name then
    label(frame, { "fs.no-recipe" })
    return
  end
  label(frame, { "", { "fs.col-recipe" }, ": ", recipe_text(name .. "@" .. quality) })
  local f = model.figures(m, game.tick, st.minutes)
  local fluids = held_fluids(e)
  local t = frame.add({ type = "table", column_count = 5, draw_horizontal_line_after_headers = true })
  t.style.horizontal_spacing = 16
  -- The Short column has no header: an empty locale value is dropped by the game and shows as
  -- "Unknown key: fs.info-short" (found in game, Dec 9, 2026).
  for _, h in ipairs({ "ingredient", "held", "per-craft", "per-minute" }) do label(t, { "fs.info-" .. h }, "bold_label") end
  label(t, "", "bold_label")
  local short = {}
  for _, ing in pairs(recipe.ingredients) do
    local held
    local icon
    if ing.type == "fluid" then
      held = fluids[ing.name] or 0
      icon = "[fluid=" .. ing.name .. "] "
    else
      held = held_items(e, ing.name, quality)
      icon = quality == "normal" and ("[item=" .. ing.name .. "] ") or ("[item=" .. ing.name .. ",quality=" .. quality .. "] ")
    end
    local p = ing.type == "fluid" and prototypes.fluid[ing.name] or prototypes.item[ing.name]
    -- A click opens the Items tab for it, with this machine's network first.
    local link = label(t, { "", icon, p and p.localised_name or ing.name })
    link.tooltip = { "fs.info-ingredient-tooltip" }
    link.tags = { fs = "item", item_type = ing.type, item_name = ing.name,
      quality = ing.type == "fluid" and nil or quality, unit = st.selected }
    label(t, ing.type == "fluid" and string.format("%.1f", held) or tostring(held))
    label(t, rate(ing.amount))
    label(t, f.crafts_per_min and rate(ing.amount * f.crafts_per_min) or "–")
    local is_short = held < ing.amount
    local l = label(t, is_short and { "fs.info-is-short" } or "")
    if is_short then
      l.style.font_color = COLOR.short
      short[#short + 1] = icon
    end
  end
  if state == "starved" then
    local l = label(frame, #short > 0 and { "", { "fs.info-short-of" }, " ", table.concat(short, " ") } or { "fs.info-nothing-short" })
    l.style.font_color = COLOR.short
  end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local function surface_caption(s)
  if s.platform then return { "", "[img=item/space-platform-hub] ", s.platform.name } end
  if s.planet then return { "", "[planet=" .. s.planet.name .. "] ", s.localised_name or s.name } end
  return s.localised_name or s.name
end

local function surfaces_list()
  local list = {}
  for _, s in pairs(game.surfaces) do list[#list + 1] = s end
  table.sort(list, function(a, b) return a.index < b.index end)
  return list
end

local function titlebar(frame)
  local bar = frame.add({ type = "flow", direction = "horizontal" })
  bar.drag_target = frame
  bar.style.horizontal_spacing = 8
  label(bar, { "fs.title" }, "frame_title").ignored_by_interaction = true
  local drag = bar.add({ type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true })
  drag.style.horizontally_stretchable = true
  drag.style.height = 24
  bar.add({ type = "sprite-button", sprite = "utility/close", style = "frame_action_button", tooltip = { "fs.close" },
    tags = { fs = "close" } })
end

local function toolbar(player, parent)
  local st = state(player)
  local bar = parent.add({ type = "flow", direction = "horizontal" })
  bar.style.vertical_align = "center"
  bar.style.horizontal_spacing = 12
  local tabs = bar.add({ type = "flow", direction = "horizontal" })
  tabs.style.horizontal_spacing = 0
  for _, tab in ipairs({ "machines", "items" }) do
    local b = tabs.add({ type = "button", caption = { "fs.tab-" .. tab }, tooltip = { "fs.tab-" .. tab .. "-tooltip" },
      tags = { fs = "tab", tab = tab } })
    b.toggled = (st.tab or "machines") == tab
  end
  local items, selected = {}, 1
  st.surfaces = {}
  for i, s in ipairs(surfaces_list()) do
    items[i] = surface_caption(s)
    st.surfaces[i] = s.index
    if s.index == st.surface then selected = i end
  end
  st.surface = st.surfaces[selected] or st.surface
  bar.add({ type = "drop-down", items = items, selected_index = selected, tooltip = { "fs.surface-tooltip" }, tags = { fs = "surface" } })
  bar.add({ type = "drop-down", items = { { "fs.window-5" }, { "fs.window-60" } }, selected_index = st.minutes == 5 and 1 or 2,
    tooltip = { "fs.window-tooltip" }, tags = { fs = "minutes" } })

  if st.tab == "items" then
    -- Two pickers: the signal picker can't choose a quality (found in game, Dec 9, 2026), so
    -- items use item-with-quality and fluids, which have none, their own.
    label(bar, { "fs.items-item" })
    local pick = bar.add({ type = "choose-elem-button", elem_type = "item-with-quality", tooltip = { "fs.items-item-tooltip" },
      tags = { fs = "item-pick", kind = "item" } })
    if st.item and st.item.type == "item" then pick.elem_value = { name = st.item.name, quality = st.item.quality or "normal" } end
    label(bar, { "fs.items-fluid" })
    local fpick = bar.add({ type = "choose-elem-button", elem_type = "fluid", tooltip = { "fs.items-fluid-tooltip" },
      tags = { fs = "item-pick", kind = "fluid" } })
    if st.item and st.item.type == "fluid" then fpick.elem_value = st.item.name end
    return
  end
  label(bar, { "fs.filter" })
  local states = { { "fs.state-any" } }
  for i, key in ipairs(STATE_KEYS) do states[i + 1] = { "fs.state-" .. key } end
  bar.add({ type = "drop-down", items = states, selected_index = (st.now_state or 0) + 1, tooltip = { "fs.state-filter-tooltip" },
    tags = { fs = "now-state" } })
  local kind = bar.add({ type = "choose-elem-button", elem_type = "entity", tooltip = { "fs.kind-tooltip" }, tags = { fs = "kind" },
    elem_filters = { { filter = "crafting-machine" } } })
  kind.elem_value = st.kind
  local rec = bar.add({ type = "choose-elem-button", elem_type = "recipe", tooltip = { "fs.recipe-tooltip" }, tags = { fs = "recipe" } })
  rec.elem_value = st.recipe
  local ing = bar.add({ type = "choose-elem-button", elem_type = "signal", tooltip = { "fs.ingredient-tooltip" }, tags = { fs = "ingredient" } })
  ing.elem_value = st.ingredient
  local q = bar.add({ type = "choose-elem-button", elem_type = "quality", tooltip = { "fs.quality-tooltip" }, tags = { fs = "quality" } })
  q.elem_value = st.quality
  if st.kind or st.recipe or st.ingredient or st.now_state or st.quality then
    bar.add({ type = "button", caption = { "fs.clear-filters" }, tags = { fs = "clear" } })
  end
end

local function body_of(player)
  local frame = player.gui.screen[WINDOW]
  return frame and frame.valid and frame.fs_inside.fs_pane.fs_body
end

-- Draws what the player's state holds: totals, Info, the table.
function M.render(player)
  local body = body_of(player)
  if not body then return end
  local st = state(player)
  if st.tab == "items" then
    render_items(player, st, body)
    render_info(player, st, body)
    return
  end
  render_totals(st, body)
  render_info(player, st, body)
  render_table(player, st, body)
end

-- The window is built again where it stands (a filter changed).
local function rebuild(player)
  if not player.gui.screen[WINDOW] then return end
  M.open(player)
end

function M.open(player)
  local screen = player.gui.screen
  local st = state(player)
  local old = screen[WINDOW]
  if old then
    st.location = old.location
    old.destroy()
  end
  local frame = screen.add({ type = "frame", name = WINDOW, direction = "vertical" })
  -- Where the player left it, or centred the first time. auto_center would win over a location
  -- set after it, so it is set only when there is none (Dec 8, 2026: sorting moved the window).
  if st.location then frame.location = st.location else frame.auto_center = true end
  titlebar(frame)
  local inside = frame.add({ type = "frame", name = "fs_inside", style = "inside_deep_frame", direction = "vertical" })
  local top = inside.add({ type = "frame", style = "subheader_frame" })
  top.style.horizontally_stretchable = true
  toolbar(player, top)
  local pane = inside.add({ type = "scroll-pane", name = "fs_pane", vertical_scroll_policy = "auto-and-reserve-space",
    horizontal_scroll_policy = "auto" })
  pane.style.maximal_height = 680
  pane.style.minimal_width = 1000
  pane.style.padding = 12
  local body = pane.add({ type = "flow", name = "fs_body", direction = "vertical" })
  body.style.vertical_spacing = 8
  body.add({ type = "label", name = "fs_totals" }).style.single_line = false
  player.opened = frame
  player.set_shortcut_toggled(M.SHORTCUT, true)
  -- A new list for these filters; the old one, if any, shows until it is ready.
  if st.result and st.result.key ~= M.key(st) then st.result = nil end
  if st.items_result and st.items_result.key ~= M.items_key(st) then
    st.items_result = nil
    st.logistics = nil
  end
  start_job(player, game.tick)
  M.render(player)
end

function M.items_key(st)
  local item = st.item
  return table.concat({ st.surface, st.minutes, item and item.type or "", item and item.name or "", item and item.quality or "" }, "|")
end

-- What the shown result was worked out for; a filter change makes a new one.
function M.key(st)
  return table.concat({ st.surface, st.minutes, tostring(st.now_state), tostring(st.kind), tostring(st.recipe),
    tostring(st.ingredient and st.ingredient.name), tostring(st.quality), st.sort, tostring(st.desc) }, "|")
end

function M.close(player)
  local frame = player.gui.screen[WINDOW]
  local st = storage.gui and storage.gui[player.index]
  if frame and frame.valid then
    if st then st.location = frame.location end
    frame.destroy()
  end
  player.set_shortcut_toggled(M.SHORTCUT, false)
  if st then st.job = nil end
end

function M.toggle(player)
  if player.gui.screen[WINDOW] then M.close(player) else M.open(player) end
end

---------------------------------------------------------------------------
-- Show: remote view at the machine
---------------------------------------------------------------------------
local function show(player, unit)
  local m = collect.db().machines[unit]
  local e = m and m.e
  if not (e and e.valid) then return end
  local ok = pcall(function() player.centered_on = e end)
  if not ok then
    pcall(function()
      player.set_controller({ type = defines.controllers.remote, position = e.position, surface = e.surface })
    end)
  end
  pcall(function() if player.zoom < SHOW_ZOOM then player.zoom = SHOW_ZOOM end end)
end

-- Show at a place (a logistic network's first cell).
local function show_at(player, surface_index, x, y)
  local surface = game.surfaces[surface_index]
  if not surface then return end
  pcall(function()
    player.set_controller({ type = defines.controllers.remote, position = { x = x, y = y }, surface = surface })
  end)
  pcall(function() if player.zoom < SHOW_ZOOM then player.zoom = SHOW_ZOOM end end)
end

---------------------------------------------------------------------------
-- Events (registered in control.lua)
---------------------------------------------------------------------------
function M.on_shortcut(e)
  if e.prototype_name ~= M.SHORTCUT then return end
  M.toggle(game.get_player(e.player_index))
end

-- Returns true when the click was this window's.
function M.on_click(e)
  local el = e.element
  if not (el and el.valid and el.tags and el.tags.fs) then return false end
  local player = game.get_player(e.player_index)
  local st = state(player)
  local action = el.tags.fs
  if action == "close" then
    M.close(player)
  elseif action == "show" then
    show(player, el.tags.unit)
  elseif action == "show-at" then
    show_at(player, el.tags.surface, el.tags.x, el.tags.y)
  elseif action == "tab" then
    if (st.tab or "machines") ~= el.tags.tab then
      st.tab = el.tags.tab
      rebuild(player)
    else
      el.toggled = true
    end
  elseif action == "item" then
    -- From an ingredient in Info: the Items tab for it, this machine's network first.
    st.tab = "items"
    st.item = { type = el.tags.item_type, name = el.tags.item_name, quality = el.tags.quality }
    st.from = el.tags.unit
    rebuild(player)
  elseif action == "info" then
    st.selected = (st.selected ~= el.tags.unit) and el.tags.unit or nil
    local body = body_of(player)
    if body then render_info(player, st, body) end
  elseif action == "info-close" then
    st.selected = nil
    local body = body_of(player)
    if body then render_info(player, st, body) end
  elseif action == "sort" then
    if st.sort == el.tags.key then st.desc = not st.desc
    else
      st.sort = el.tags.key
      st.desc = not (el.tags.key == "machine" or el.tags.key == "recipe")
    end
    -- Only the table changes: the old one stays until the new order is ready, then it is
    -- built again with the new header arrows (render_table sees the sort changed).
    start_job(player, game.tick)
  elseif action == "clear" then
    st.kind, st.recipe, st.ingredient, st.now_state, st.quality = nil, nil, nil, nil, nil
    st.result = nil
    rebuild(player)
  else
    return false
  end
  return true
end

function M.on_selection(e)
  local el = e.element
  if not (el and el.valid and el.tags and el.tags.fs) then return end
  local player = game.get_player(e.player_index)
  local st = state(player)
  local what = el.tags.fs
  if what == "surface" then
    st.surface = st.surfaces and st.surfaces[el.selected_index] or st.surface
  elseif what == "minutes" then
    st.minutes = el.selected_index == 1 and 5 or 60
  elseif what == "now-state" then
    st.now_state = el.selected_index > 1 and (el.selected_index - 1) or nil
  else
    return
  end
  st.result = nil
  rebuild(player)
end

function M.on_elem_changed(e)
  local el = e.element
  if not (el and el.valid and el.tags and el.tags.fs) then return end
  local player = game.get_player(e.player_index)
  local st = state(player)
  local what = el.tags.fs
  local v = el.elem_value
  if what == "kind" then
    st.kind = v
  elseif what == "recipe" then
    st.recipe = v
  elseif what == "ingredient" then
    -- Items and fluids only: a virtual signal is no ingredient.
    if v and v.type ~= nil and v.type ~= "item" and v.type ~= "fluid" then
      el.elem_value = nil
      v = nil
    end
    st.ingredient = v and { type = v.type or "item", name = v.name } or nil
  elseif what == "quality" then
    st.quality = v
  elseif what == "item-pick" then
    -- item-with-quality gives { name, quality }; fluid gives a name. Picking one clears the other.
    if el.tags.kind == "fluid" then
      st.item = v and { type = "fluid", name = v } or nil
    else
      st.item = v and { type = "item", name = v.name, quality = v.quality or "normal" } or nil
    end
    st.from = nil
    st.items_result = nil
    st.logistics = nil
    rebuild(player)
    return
  else
    return
  end
  st.result = nil
  rebuild(player)
end

function M.on_closed(e)
  local el = e.element
  if el and el.valid and el.name == WINDOW then M.close(game.get_player(e.player_index)) end
end

-- A new mod version can change the window: close every open one.
function M.on_configuration_changed()
  for _, player in pairs(game.players) do
    local frame = player.gui.screen[WINDOW]
    if frame then frame.destroy() end
    player.set_shortcut_toggled(M.SHORTCUT, false)
  end
  storage.gui = {}
  uses_cache = {}
end

function M.on_player_removed(e)
  if storage.gui then storage.gui[e.player_index] = nil end
end

-- Every tick: step the running jobs; start a new one every REFRESH ticks while a window is open.
function M.on_tick(e)
  local all = storage.gui
  if not all then return end
  local tick = e.tick
  for index, st in pairs(all) do
    if st.job then
      local player = game.get_player(index)
      if not (player and player.valid and player.gui.screen[WINDOW]) then
        st.job = nil
      else
        local db = collect.db()
        if st.job.items then
          if views.step_items(db, st.job, st.job.now, collect.recipe_io) then
            local used, made = views.finish_items(st.job)
            st.items_result = { used = used, made = made, now = st.job.now, key = M.items_key(st) }
            st.job = nil
            st.pending = "logistics"
          end
        elseif views.step(db, st.job, st.job.now, uses) then
          local units, count, totals = views.finish(st.job)
          st.result = { units = units, count = count, totals = totals, now = st.job.now, key = M.key(st) }
          st.job = nil
          st.pending = "render"
        end
      end
    elseif st.pending then
      -- After a job, the logistics read and the redraw each get a tick of their own, so no
      -- tick does more than one of them (window target: no tick over 1 ms, decided Dec 9, 2026).
      local player = game.get_player(index)
      if not (player and player.valid and player.gui.screen[WINDOW]) then
        st.pending = nil
      elseif st.pending == "logistics" then
        st.logi_cache = st.logi_cache or {}
        st.logistics = M.read_logistics(player.force, st.surface, st.item, st.from, st.logi_cache, tick)
        st.pending = "render"
      else
        st.pending = nil
        M.render(player)
      end
    elseif st.next_refresh and tick >= st.next_refresh then
      local player = game.get_player(index)
      if player and player.valid and player.connected and player.gui.screen[WINDOW] then
        start_job(player, tick)
      else
        st.next_refresh = nil
      end
    end
  end
end

return M
