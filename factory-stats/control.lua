-- Factory Stats. Milestone 0: only the development probe exists (devtools.lua).
local dev = require("devtools")

local function hook(name)
  return function(e)
    local fn = dev[name]
    if fn then fn(e) end
  end
end

script.on_event(defines.events.on_tick, hook("on_tick"))
script.on_event(defines.events.on_gui_click, hook("on_gui_click"))
script.on_event(defines.events.on_gui_opened, hook("on_gui_opened"))
script.on_event("factory-stats-toggle", hook("on_toggle"))
