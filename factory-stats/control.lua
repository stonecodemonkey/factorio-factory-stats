-- Factory Stats. control.lua registers every event once (a mod has one handler per event)
-- and passes it on: the data layer (stats/collect.lua) and the development tools.
local collect = require("stats/collect")
local dev = require("devtools")

local function hook(name)
  return function(e)
    local fn = dev[name]
    if fn then fn(e) end
  end
end

script.on_init(function()
  collect.db()
  collect.scan_all()
end)

-- A new mod version, or mods added or removed: scan again. Known machines are kept.
script.on_configuration_changed(function()
  collect.db()
  collect.scan_all()
end)

for _, name in ipairs({ "on_built_entity", "on_robot_built_entity", "on_space_platform_built_entity",
  "script_raised_built", "script_raised_revive" }) do
  script.on_event(defines.events[name], collect.on_built, collect.BUILD_FILTER)
end
script.on_event(defines.events.on_entity_cloned, collect.on_built, collect.BUILD_FILTER)
script.on_event(defines.events.on_object_destroyed, collect.on_destroyed)
script.on_event(defines.events.on_runtime_mod_setting_changed, collect.on_setting_changed)
-- Research changes recipe productivity bonuses: drop the cached ones.
for _, name in ipairs({ "on_research_finished", "on_research_reversed", "on_technology_effects_reset", "on_force_reset" }) do
  script.on_event(defines.events[name], collect.forget_research)
end

local dev_tick = hook("on_tick")
script.on_event(defines.events.on_tick, function(e)
  if dev.timed then dev.timed(collect.on_tick, e) else collect.on_tick(e) end
  dev_tick(e)
end)
script.on_event(defines.events.on_gui_click, hook("on_gui_click"))
script.on_event(defines.events.on_gui_opened, hook("on_gui_opened"))
