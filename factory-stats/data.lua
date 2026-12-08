-- The window will open from a keybinding (spec section 4). Milestone 0 checks the key for clashes.
data:extend({
  {
    type = "custom-input",
    name = "factory-stats-toggle",
    key_sequence = "CONTROL + SHIFT + F",
    action = "lua",
    order = "a",
  },
})
