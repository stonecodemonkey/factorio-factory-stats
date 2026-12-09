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

local function rate(x)
  if not x then return "–" end
  if x >= 100 then return string.format("%.0f", x) end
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
  st.job = views.new_job({
    surface = st.surface, minutes = st.minutes, now_state = st.now_state, kind = st.kind,
    recipe = st.recipe, ingredient = st.ingredient and st.ingredient.name, sort = st.sort, descending = st.desc,
  })
  st.job.now = tick
  st.next_refresh = tick + REFRESH
end

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------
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
  cell.add({ type = "label", name = "fs_name" }).style.minimal_width = 170
  cell.add({ type = "button", name = "fs_show", caption = { "fs.show" }, tooltip = { "fs.show-tooltip" }, style = "mini_button_aligned_to_text_vertically" })
  cell.add({ type = "button", name = "fs_info_button", caption = { "fs.info" }, tooltip = { "fs.info-tooltip" }, style = "mini_button_aligned_to_text_vertically" })
  t.add({ type = "label" }).style.minimal_width = 160
  t.add({ type = "label" }).style.minimal_width = 110
  t.add({ type = "label" })
  local bar = t.add({ type = "flow", direction = "horizontal" })
  bar.style.horizontal_spacing = 0
  bar.style.width = BAR_WIDTH
  bar.style.vertical_align = "center"
  for _, key in ipairs({ "working", "starved", "blocked", "other" }) do
    local p = bar.add({ type = "progressbar", name = "fs_" .. key, value = 1 })
    p.style.color = COLOR[key]
    p.style.bar_width = 12
    p.style.width = 0
    p.visible = false
  end
  t.add({ type = "label" })
  t.add({ type = "label" })
end

-- Each share's part of the bar; the parts never add up to more than BAR_WIDTH.
local function set_bar(bar, f, tooltip)
  local used = 0
  for _, key in ipairs({ "working", "starved", "blocked", "other" }) do
    local p = bar["fs_" .. key]
    local w = math.min(math.floor((f[key] or 0) * BAR_WIDTH + 0.5), BAR_WIDTH - used)
    used = used + w
    p.visible = w > 0
    p.style.width = w
    p.tooltip = tooltip or ""
  end
  bar.tooltip = tooltip or ""
end

local function fill_row(cells, i, unit, db, now, minutes)
  local base = (i - 1) * COLUMNS
  local first = cells[base + 1]
  local m = db.machines[unit]
  local tags = { fs = "show", unit = unit }
  first.fs_show.tags = tags
  first.fs_info_button.tags = { fs = "info", unit = unit }
  if not (m and m.e and m.e.valid) then
    first.fs_name.caption = { "fs.gone" }
    for c = 2, COLUMNS do if cells[base + c].type == "label" then cells[base + c].caption = "" end end
    set_bar(cells[base + 5], {}, nil)
    return
  end
  local e = m.e
  local proto = prototypes.entity[m.name]
  first.fs_name.caption = { "", "[entity=" .. m.name .. "] ", proto and proto.localised_name or m.name,
    string.format(" (%d, %d)", math.floor(e.position.x), math.floor(e.position.y)) }
  local f = model.figures(m, now, minutes)
  local grey = not f.enough
  cells[base + 2].caption = m.recipe == nil and { "fs.not-read-yet" } or recipe_text(m.recipe or nil)
  local s = m.state and STATE_KEYS[m.state]
  local now_cell = cells[base + 3]
  now_cell.caption = s and { "", { "fs.state-" .. s }, " ", duration(now - (m.since or now)) } or { "fs.not-sampled" }
  now_cell.style.font_color = s and (COLOR[s] or COLOR.grey) or COLOR.grey
  cells[base + 4].caption = pct(f.availability)
  local tip = { "fs.bar-tooltip", pct(f.working), pct(f.starved), pct(f.blocked), pct(f.other), pct(f.down), tostring(f.samples) }
  set_bar(cells[base + 5], f, tip)
  cells[base + 6].caption = pct(f.performance)
  cells[base + 7].caption = rate(f.crafts_per_min)
  for _, c in ipairs({ 4, 6, 7 }) do cells[base + c].style.font_color = grey and COLOR.grey or { 1, 1, 1 } end
  cells[base + 4].tooltip = grey and { "fs.few-samples", tostring(f.samples) } or ""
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
  if not (t and t.valid and #t.children == COLUMNS * (rows + 1) and t.tags.sort == st.sort .. tostring(st.desc)) then
    if t and t.valid then t.destroy() end
    t = body.add({ type = "table", name = "fs_table", column_count = COLUMNS, draw_horizontal_line_after_headers = true,
      tags = { sort = st.sort .. tostring(st.desc) } })
    t.style.horizontal_spacing = 14
    add_heads(t, st)
    for _ = 1, rows do add_row(t) end
  end
  local all = t.children
  local cells = {}
  for i = COLUMNS + 1, #all do cells[#cells + 1] = all[i] end
  for i, unit in ipairs(res.units) do fill_row(cells, i, unit, db, now, st.minutes) end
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
    top.add({ type = "button", caption = { "fs.info-close" }, tags = { fs = "info-close" }, style = "mini_button_aligned_to_text_vertically" })
    return
  end
  local proto = prototypes.entity[e.name]
  local status = status_name(e.status)
  local state = status and STATE_KEYS[model.state_of(status)] or "other"
  label(top, { "", "[entity=" .. e.name .. "] ", proto and proto.localised_name or e.name,
    string.format(" (%d, %d)  ", math.floor(e.position.x), math.floor(e.position.y)) }, "bold_label")
  local sl = label(top, { "", { "fs.state-" .. state }, ": ", status and { "entity-status." .. status:gsub("_", "-") } or "?" })
  sl.style.font_color = COLOR[state] or COLOR.grey
  local gap = top.add({ type = "empty-widget" })
  gap.style.horizontally_stretchable = true
  top.add({ type = "button", caption = { "fs.show" }, tags = { fs = "show", unit = st.selected }, style = "mini_button_aligned_to_text_vertically" })
  top.add({ type = "button", caption = { "fs.info-close" }, tags = { fs = "info-close" }, style = "mini_button_aligned_to_text_vertically" })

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
  for _, h in ipairs({ "ingredient", "held", "per-craft", "per-minute", "short" }) do label(t, { "fs.info-" .. h }, "bold_label") end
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
    label(t, { "", icon, p and p.localised_name or ing.name })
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
  if st.kind or st.recipe or st.ingredient or st.now_state then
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
  body.add({ type = "label", name = "fs_totals" })
  player.opened = frame
  player.set_shortcut_toggled(M.SHORTCUT, true)
  -- A new list for these filters; the old one, if any, shows until it is ready.
  if st.result and st.result.key ~= M.key(st) then st.result = nil end
  start_job(player, game.tick)
  M.render(player)
end

-- What the shown result was worked out for; a filter change makes a new one.
function M.key(st)
  return table.concat({ st.surface, st.minutes, tostring(st.now_state), tostring(st.kind), tostring(st.recipe),
    tostring(st.ingredient and st.ingredient.name), st.sort, tostring(st.desc) }, "|")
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
    st.kind, st.recipe, st.ingredient, st.now_state = nil, nil, nil, nil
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
        if views.step(db, st.job, st.job.now, uses) then
          local units, count, totals = views.finish(st.job)
          st.result = { units = units, count = count, totals = totals, now = st.job.now, key = M.key(st) }
          st.job = nil
          M.render(player)
        end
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
