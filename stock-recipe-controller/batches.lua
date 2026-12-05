-- 批次状态独立于界面：同一运算器一次只锁存一批。
local M = {limit = 8, target_limit = 8, input_limit = 8}

function M.new(low, high)
  return {low = low or 100, high = high or 200, targets = {}, inputs = {}}
end

-- 只在旧规则能无损装进新面板时迁移。不同阈值不能强行合并。
function M.migrate(rows, external)
  local batches, inputs, current, active = {}, {}, nil, nil
  for i = 1, 8 do
    if external and external[i] then inputs[#inputs + 1] = external[i] end
  end
  if #inputs > M.input_limit then return nil end
  for _, row in ipairs(rows or {}) do
    if row.item then
      if not current or current.low ~= row.low or current.high ~= row.high
        or #current.targets >= M.target_limit then
        if #batches == M.limit then return nil end
        current = M.new(row.low, row.high)
        for i, item in ipairs(inputs) do current.inputs[i] = item end
        batches[#batches + 1] = current
      end
      -- 按物品保存旧目标，不把自动选配方永久锁死在迁移时的科技状态。
      current.targets[#current.targets + 1] = {item = row.item}
      if row.active and not active then active = current end
    end
  end
  if #batches == 0 then
    local batch = M.new()
    for i, item in ipairs(inputs) do batch.inputs[i] = item end
    batches[1] = batch
  end
  return batches, active
end

function M.resolve(target, by_item, by_recipe)
  if not target then return end
  if target.recipe then return by_recipe[target.recipe] end
  return target.item and by_item[target.item] or nil
end

local function valid(batch)
  return batch.low > 0 and batch.high >= batch.low
end

local function first_below(batch, stock, by_item, by_recipe, threshold, keep_unavailable)
  if not valid(batch) then return end
  for i = 1, M.target_limit do
    local target = batch.targets[i]
    if target then
      local recipe = M.resolve(target, by_item, by_recipe)
      if recipe then
        local missing = threshold - (stock[recipe.item] or 0)
        if missing > 0 then return recipe, missing, i end
      elseif keep_unavailable then
        return false
      end
    end
  end
end

function M.select(entry, stock, by_item, by_recipe)
  local active = entry.active_batch
  local slot = entry.active_slot or (entry.progress and entry.progress.slot)
  entry.progress = nil
  local function output(recipe, batch, slot)
    if not recipe then return end
    entry.progress = {slot = slot, item = recipe.item, count = stock[recipe.item] or 0, goal = batch.high}
    return recipe.name
  end
  if active then
    local recipe = slot and M.resolve(active.targets[slot], by_item, by_recipe)
    if valid(active) and recipe and (stock[recipe.item] or 0) < active.high then
      entry.active_slot = slot
      return output(recipe, active, slot)
    end
    entry.active_batch, entry.supply, entry.active_slot = nil, nil, nil
  end
  for _, batch in ipairs(entry.batches) do
    local recipe, _, next_slot = first_below(batch, stock, by_item, by_recipe, batch.low, false)
    if recipe then
      entry.active_batch, entry.active_slot = batch, next_slot
      return output(recipe, batch, next_slot)
    end
  end
end

return M
