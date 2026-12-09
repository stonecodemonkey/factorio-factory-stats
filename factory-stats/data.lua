-- The window opens from a shortcut-bar button. No keybinding for now (spec section 4: the
-- keys tried were taken, decided Dec 8, 2026).
data:extend({
  {
    type = "shortcut",
    name = "factory-stats-toggle",
    action = "lua",
    toggleable = true,
    icon = "__base__/graphics/icons/assembling-machine-2.png",
    icon_size = 64,
    small_icon = "__base__/graphics/icons/assembling-machine-2.png",
    small_icon_size = 64,
    order = "t[factory-stats]",
  },
})
