-- 批次状态独立于界面：同一运算器一次只锁存一批。
local M = {limit = 8, target_limit = 8, input_limit = 4}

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

local function earlier_source(entry, before, item, by_item, by_recipe)
  for _, batch in ipairs(entry.batches) do
    if batch == before then break end
    if valid(batch) then
      for i = 1, M.target_limit do
        local recipe = M.resolve(batch.targets[i], by_item, by_recipe)
        if recipe and recipe.item == item then return batch, recipe end
      end
    end
  end
end

function M.select(entry, stock, by_item, by_recipe, follow)
  local active = entry.active_batch
  entry.progress = nil
  local function output(recipe, amount, batch, slot)
    if not recipe then return end
    entry.progress = {slot = slot, item = recipe.item, count = stock[recipe.item] or 0, goal = batch.high}
    local function run(option, missing, owner, visiting, remember)
      local external = {}
      for _, item in pairs(owner.inputs) do external[item] = true end
      local function route(item, shortage, chain)
        local source, input_recipe = earlier_source(entry, owner, item, by_item, by_recipe)
        if not source then return end
        -- 因后批实际缺料而回补，可以高于前批的平时启动下限；
        -- 供应量至少满足缺口，同时不低于前批配置的补货上限。
        local have = stock[item] or 0
        local goal = math.max(source.high, have + shortage)
        if remember then entry.supply = {item = item, goal = goal} end
        -- 只回补这一种必需原料；它再缺料时可以继续向更早批次追溯。
        return run(input_recipe, goal - have, source, chain, false)
      end
      -- 没有可制造的子配方时，保留目标配方信号供蓝箱发起请求。
      return follow(option.item, missing, stock, by_item, visiting, external, option, route) or option.name
    end
    local supply = entry.supply
    if supply then
      local source, supplying = earlier_source(entry, batch, supply.item, by_item, by_recipe)
      local missing = supply.goal - (stock[supply.item] or 0)
      if source and missing > 0 then
        entry.progress.supply = {item = supply.item, count = stock[supply.item] or 0, goal = supply.goal}
        return run(supplying, missing, source, {}, false)
      end
      entry.supply = nil
    end
    local result = run(recipe, amount, batch, {}, true)
    if entry.supply then
      local item = entry.supply.item
      entry.progress.supply = {item = item, count = stock[item] or 0, goal = entry.supply.goal}
    end
    return result
  end
  if active then
    local recipe, amount, slot = first_below(active, stock, by_item, by_recipe, active.high, true)
    if recipe ~= nil then return output(recipe, amount, active, slot) end
    entry.active_batch, entry.supply = nil, nil
  end
  for _, batch in ipairs(entry.batches) do
    if first_below(batch, stock, by_item, by_recipe, batch.low, false) then
      entry.active_batch = batch
      local recipe, amount, slot = first_below(batch, stock, by_item, by_recipe, batch.high, true)
      return output(recipe, amount, batch, slot)
    end
  end
end

return M
