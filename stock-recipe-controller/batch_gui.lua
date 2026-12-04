local batches = require("batches")
local M = {}
local prefix = "stock-recipe-controller."
local function label(key) return {prefix .. key} end

function M.render(scroll, frame, entry, resolve)
  frame.add{type = "label", name = "batch_progress"}
  for index, batch in ipairs(entry.batches) do
    local card = scroll.add{type = "frame", name = "batch_card_" .. index, direction = "vertical"}
    local header = card.add{type = "flow", name = "batch_header", direction = "horizontal"}
    header.add{type = "label", name = "batch_heading", style = "bold_label", caption = {prefix .. "batch", index}}
    for _, key in ipairs({"low", "high"}) do
      header.add{type = "label", caption = label(key)}
      local field = header.add{
        type = "textfield", text = tostring(batch[key]), numeric = true,
        allow_decimal = false, allow_negative = false, tags = {batch = index, threshold = key}
      }
      field.style.width = 66
    end
    local up = header.add{type = "button", caption = "↑", tags = {batch = index, batch_action = "up"}}
    local down = header.add{type = "button", caption = "↓", tags = {batch = index, batch_action = "down"}}
    up.enabled, down.enabled = index > 1, index < #entry.batches
    header.add{type = "button", caption = "×", tooltip = label("delete-batch"),
      tags = {batch = index, batch_action = "remove"}}
    local grids = card.add{type = "flow", name = "batch_grids", direction = "horizontal"}
    local recipes = grids.add{type = "flow", name = "batch_recipes", direction = "vertical"}
    recipes.add{type = "label", caption = label("batch-recipes")}
    local left = recipes.add{type = "table", name = "batch_targets", column_count = 4}
    for i = 1, batches.target_limit do
      local target = batch.targets[i]
      left.add{type = "choose-elem-button", name = "batch_slot_" .. i, elem_type = "recipe",
        recipe = resolve(target), tags = {batch = index, target_slot = i}}
    end
    local inputs = grids.add{type = "flow", direction = "vertical"}
    inputs.add{type = "label", caption = label("batch-inputs")}
    local right = inputs.add{type = "table", column_count = 2}
    for i = 1, batches.input_limit do
      right.add{type = "choose-elem-button", elem_type = "item", item = batch.inputs[i],
        tags = {batch = index, input_slot = i}}
    end
  end
  local add = frame.add{type = "button", caption = label("add-batch"), tags = {batch_action = "add"}}
  add.enabled = #entry.batches < batches.limit
  M.refresh(frame, entry)
end

local function name_of_item(item)
  local proto = prototypes.item[item]
  return proto and proto.localised_name or item
end

-- 面板打开时立即渲染，之后由控制器现有的 20 tick 循环更新正在看此面板的人。
function M.refresh(frame, entry)
  local progress, active = entry.progress, entry.active_batch
  local status = frame.batch_progress
  local state = frame.tags
  local active_index
  for i, batch in ipairs(entry.batches) do
    if batch == active then active_index = i; break end
  end
  local slot = progress and progress.slot
  local scroll = frame.batch_scroll
  local function heading(index, highlight)
    local card = index and scroll["batch_card_" .. index]
    if not card then return end
    local title = card.batch_header.batch_heading
    title.caption = {prefix .. (highlight and "active-batch" or "batch"), index}
    title.style.font_color = highlight and {r = 0.45, g = 1, b = 0.48} or {r = 1, g = 1, b = 1}
  end
  local function mark(index, number, highlight)
    local card = index and scroll["batch_card_" .. index]
    if not card or not number then return end
    card.batch_grids.batch_recipes.batch_targets["batch_slot_" .. number].style =
      highlight and "yellow_slot_button" or "slot_button"
  end
  if state.active_index ~= active_index or state.active_slot ~= slot then
    heading(state.active_index, false)
    mark(state.active_index, state.active_slot, false)
    heading(active_index, true)
    mark(active_index, slot, true)
    state.active_index, state.active_slot = active_index, slot
    frame.tags = state
  end
  if progress then
    local caption = {prefix .. "batch-progress", name_of_item(progress.item), progress.count, progress.goal}
    local supply = progress.supply
    if supply then
      caption = {"", caption, "  |  ",
        {prefix .. "batch-supply", name_of_item(supply.item), supply.count, supply.goal}}
    end
    status.caption = caption
  elseif active_index then
    status.caption = label("batch-waiting")
  else
    status.caption = label("batch-idle")
  end
end

return M
