local name = "stock-recipe-controller"
local entity = table.deepcopy(data.raw["constant-combinator"]["constant-combinator"])
entity.name = name
entity.minable.result = name
entity.fast_replaceable_group = nil
entity.next_upgrade = nil

local item = table.deepcopy(data.raw.item["constant-combinator"])
item.name = name
item.place_result = name
item.order = item.order .. "[stock-recipe-controller]"

data:extend{
  entity,
  item,
  {
    type = "recipe", name = name, enabled = false,
    ingredients = {
      {type = "item", name = "constant-combinator", amount = 1},
      {type = "item", name = "electronic-circuit", amount = 1}
    },
    results = {{type = "item", name = name, amount = 1}}
  }
}
table.insert(data.raw.technology["circuit-network"].effects, {type = "unlock-recipe", recipe = name})
