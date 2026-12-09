-- Map settings (spec section 7).
data:extend({
  {
    type = "int-setting",
    name = "factory-stats-samples-per-tick",
    setting_type = "runtime-global",
    -- 20 (decided Dec 9, 2026): about 0.1 ms a tick at most whatever the factory's size;
    -- every machine is sampled every 5 s up to 6,000 machines, less often above.
    default_value = 20,
    minimum_value = 5,
    maximum_value = 500,
    order = "a",
  },
})
