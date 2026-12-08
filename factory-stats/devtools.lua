-- Development tools. Commands are for development only; players use the GUI.
-- A release build will replace this file with a stub returning {} (never nil:
-- require turns nil into true) and leave out the modules only it loads.
local probe = require("probe")

probe.register()

-- Hooks for control.lua. The release stub has none of them.
return {
  on_tick = probe.on_tick,
  on_gui_click = probe.on_gui_click,
  on_gui_opened = probe.on_gui_opened,
  on_toggle = probe.on_toggle,
}
