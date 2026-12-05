-- 纯 Lua 配方选择器，不直接访问 Factorio 对象，方便直接传入库存和配方做测试。
-- 每轮只返回一个当前可执行的配方名；补货是否已经启动由 rows 中的 active 保存。
local Planner = {}

-- 沿着目标物品的缺料向下查找，找到第一个当前可执行的子配方就返回。
-- visiting 只标记本次递归链上的物品，遇到循环依赖时停止当前分支。
local function next_recipe(item, amount, stock, recipes, visiting, external, exact_recipe, route)
  local recipe = exact_recipe or recipes[item]
  if not recipe or visiting[item] then return end
  visiting[item] = true

  -- 为补足目标数量向上取整计算制作次数。一次产出多件的配方不按一件一次计算。
  local crafts = math.ceil(amount / recipe.yield)
  local ready = true
  for _, ingredient in ipairs(recipe.ingredients) do
    local available = stock[ingredient.name] or 0
    -- 是否能开工只看够不够做一次；要不要先补原料，则看补满目标后的总用量。
    if available < ingredient.amount then ready = false end
    local shortage = ingredient.amount * crafts - available
    if shortage > 0 and not visiting[ingredient.name] then
      -- 批次可接管明确配置在前批的原料；没有接管时沿用原有外供规则。
      local dependency = route and route(ingredient.name, shortage, visiting)
      if not dependency and not external[ingredient.name] then
        dependency = next_recipe(ingredient.name, shortage, stock, recipes, visiting, external, nil, route)
      end
      if dependency then
        visiting[item] = nil
        return dependency
      end
    end
  end

  visiting[item] = nil
  if ready then return recipe.name end
end

-- 先更新所有目标的补货状态，再按列表顺序选可执行配方。
-- 外供名单只约束作为原料递归的情形；外供物品本身仍可被配置成独立目标。
Planner.next_recipe = next_recipe

function Planner.select(rows, stock, recipes, external_slots)
  local external = {}
  for _, item in pairs(external_slots or {}) do external[item] = true end

  -- 即使高优先级目标正在占用输出，也更新其他目标的状态。
  -- 低于下限才启动，达到上限才停止；在两条线之间保持上一轮状态，防止来回切配方。
  for _, row in ipairs(rows) do
    local count = stock[row.item] or 0
    if not row.item or row.high <= 0 or row.low > row.high or count >= row.high then
      row.active = false
    elseif count < row.low then
      row.active = true
    end
  end

  for _, row in ipairs(rows) do
    if row.active then
      -- 活动中的目标按「补到上限」算缺口。如果这行没找到可执行配方，继续尝试下一行。
      local shortage = row.high - (stock[row.item] or 0)
      local recipe = next_recipe(row.item, shortage, stock, recipes, {}, external)
      if recipe then return recipe, row end
    end
  end
end

return Planner
