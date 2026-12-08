-- Map settings (spec section 7).
data:extend({
  {
    type = "int-setting",
    name = "factory-stats-samples-per-tick",
    setting_type = "runtime-global",
    default_value = 50,
    minimum_value = 5,
    maximum_value = 500,
    order = "a",
  },
})
