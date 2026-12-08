-- Development tools. Commands are for development only; players use the GUI.
-- A release build will replace this file with a stub returning {} (never nil:
-- require turns nil into true) and leave out the modules only it loads.
local collect = require("stats/collect")
local report = require("stats/report")
local probe = require("probe")
local scenes = require("scenes")
local kit = require("kit")

local FILE = "factory-stats-data.txt"

local function where(m)
  local e = m.e
  if not (e and e.valid) then return "(gone)" end
  return string.format("[gps=%d,%d,%s]", math.floor(e.position.x), math.floor(e.position.y), e.surface.name)
end

-- /fstats-data measure: the data layer's own cost over 10 s.
local timing = nil

local function data_text(minutes)
  local db = collect.db()
  local extra = {}
  local ok, size = pcall(function() return #serpent.dump(db) end)
  extra[#extra + 1] = "storage.stats: about " .. (ok and string.format("%.0f KB", size / 1024) or "?") .. " serialized."
  local text = report.text(db, game.tick, minutes, where, extra)
  return text
end

commands.add_command("fstats-data", "Development, read-only: writes the data layer's figures to script-output/" .. FILE .. ". /fstats-data [minutes] (default 60) | measure", function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  local arg = cmd.parameter and cmd.parameter:match("^%s*(.-)%s*$") or ""
  if arg == "measure" then
    timing = { left = 600, ticks = 0, profiler = helpers.create_profiler(true), player = cmd.player_index }
    if player then player.print("Factory Stats: timing the data layer for 10 s.") end
    return
  end
  helpers.write_file(FILE, data_text(tonumber(arg) or 60))
  if player then player.print("Factory Stats: data written to script-output/" .. FILE .. ".") end
end)

probe.register()
kit.register()
scenes.register(kit)

-- Hooks for control.lua. The release stub has none of them.
return {
  -- Runs the data layer's tick, timed while /fstats-data measure runs.
  timed = function(fn, e)
    if not timing then return fn(e) end
    timing.profiler.restart()
    fn(e)
    timing.profiler.stop()
    timing.ticks = timing.ticks + 1
    timing.left = timing.left - 1
    if timing.left <= 0 then
      timing.profiler.divide(timing.ticks)
      local db = collect.db()
      local player = game.get_player(timing.player)
      local msg = { "", "Factory Stats data layer: ", tostring(#db.list), " machines, ", timing.profiler, " a tick on average over ", tostring(timing.ticks), " ticks." }
      helpers.write_file("factory-stats-measure.txt", msg)
      helpers.write_file("factory-stats-measure.txt", "\n", true)
      if player then player.print(msg) end
      timing = nil
    end
  end,
  on_tick = function(e)
    probe.on_tick(e)
    scenes.on_tick(e)
  end,
  on_gui_click = probe.on_gui_click,
  on_gui_opened = probe.on_gui_opened,
}
