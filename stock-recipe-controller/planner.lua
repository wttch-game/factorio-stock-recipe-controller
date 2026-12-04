local Planner = {}

local function next_recipe(item, amount, stock, recipes, visiting, external)
  local recipe = recipes[item]
  if not recipe or visiting[item] then return end
  visiting[item] = true

  local crafts = math.ceil(amount / recipe.yield)
  local ready = true
  for _, ingredient in ipairs(recipe.ingredients) do
    local available = stock[ingredient.name] or 0
    if available < ingredient.amount then ready = false end
    local shortage = ingredient.amount * crafts - available
    if shortage > 0 and not external[ingredient.name] then
      local dependency = next_recipe(ingredient.name, shortage, stock, recipes, visiting, external)
      if dependency then
        visiting[item] = nil
        return dependency
      end
    end
  end

  visiting[item] = nil
  if ready then return recipe.name end
end

function Planner.select(rows, stock, recipes, external_slots)
  local external = {}
  for _, item in pairs(external_slots or {}) do external[item] = true end

  -- Update every latch even while a higher priority row owns the output.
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
      local shortage = row.high - (stock[row.item] or 0)
      local recipe = next_recipe(row.item, shortage, stock, recipes, {}, external)
      if recipe then return recipe end
    end
  end
end

return Planner
