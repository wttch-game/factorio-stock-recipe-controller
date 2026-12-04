-- 数据阶段只注册实体、物品、配方和科技解锁；运行逻辑在 control.lua。
local name = "stock-recipe-controller"
-- 复制原版常量运算器，复用外观和电路线接口。采掘产物改回本 Mod 的物品，
-- 并取消继承来的快速替换和升级关系，以免被当作原版设备升级。
local entity = table.deepcopy(data.raw["constant-combinator"]["constant-combinator"])
entity.name = name
entity.minable.result = name
entity.fast_replaceable_group = nil
entity.next_upgrade = nil

-- 背包物品指向上方新实体，确保放下的是补货运算器，不是原版常量运算器。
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
-- 随原版电路网络科技解锁，不需要单独新增科技。
table.insert(data.raw.technology["circuit-network"].effects, {type = "unlock-recipe", recipe = name})
