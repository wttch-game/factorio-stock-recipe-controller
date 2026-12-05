-- 纯 Lua 配方选择器，不直接访问 Factorio 对象，方便直接传入库存和配方做测试。
-- 每轮只返回一个当前可执行的配方名；补货是否已经启动由 rows 中的 active 保存。
local Planner = {}

function Planner.select(rows, stock, recipes)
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
      local recipe = recipes[row.item]
      if recipe then return recipe.name, row end
    end
  end
end

return Planner
