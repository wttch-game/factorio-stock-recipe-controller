local batches = require("batches")
local M = {}
local prefix = "stock-recipe-controller."
local function label(key) return {prefix .. key} end
local function spacer(flow)
  flow.add{type = "empty-widget"}.style.horizontally_stretchable = true
end

function M.render(scroll, frame, entry, resolve)
  frame.add{type = "label", name = "batch_progress"}
  for index, batch in ipairs(entry.batches) do
    if not batch.id then
      entry.last_batch_id = (entry.last_batch_id or 0) + 1
      batch.id = entry.last_batch_id
    end
    local card = scroll.add{type = "frame", name = "batch_card_" .. index, direction = "vertical"}
    local header = card.add{type = "flow", name = "batch_header", direction = "horizontal"}
    card.style.width = 660
    header.style.horizontally_stretchable = true
    local heading = header.add{type = "label", name = "batch_heading", style = "bold_label", caption = {prefix .. "batch", index}}
    heading.style.width = 168
    heading.style.single_line = true
    for _, key in ipairs({"low", "high"}) do
      local caption = header.add{type = "label", caption = label(key)}
      caption.style.width = 74
      local field = header.add{
        type = "textfield", text = tostring(batch[key]), numeric = true,
        allow_decimal = false, allow_negative = false, tags = {batch = index, threshold = key}
      }
      field.style.width = 78
    end
    spacer(header)
    local up = header.add{type = "button", caption = "↑", tags = {batch = index, batch_action = "up"}}
    local down = header.add{type = "button", caption = "↓", tags = {batch = index, batch_action = "down"}}
    up.enabled, down.enabled = index > 1, index < #entry.batches
    local remove = header.add{type = "button", caption = "×", tooltip = label("delete-batch"),
      tags = {batch = index, batch_id = batch.id, batch_action = "remove"}}
    for _, button in ipairs({up, down, remove}) do
      button.style.padding = 0
      button.style.size = {24, 24}
    end
    local grids = card.add{type = "flow", name = "batch_grids", direction = "horizontal"}
    local recipes = grids.add{type = "flow", name = "batch_recipes", direction = "vertical"}
    local title = recipes.add{type = "flow"}
    title.add{type = "label", caption = label("batch-recipes")}
    title.add{type = "button", caption = label("sort-targets"), tags = {batch = index, batch_action = "sort"}}
    local left = recipes.add{type = "table", name = "batch_targets", column_count = 4}
    for i = 1, batches.target_limit do
      local target = batch.targets[i]
      left.add{type = "choose-elem-button", name = "batch_slot_" .. i, elem_type = "recipe",
        recipe = resolve(target), tags = {batch = index, target_slot = i}}
    end
    grids.style.horizontally_stretchable = true
    spacer(grids)
    local inputs = grids.add{type = "flow", direction = "vertical"}
    inputs.add{type = "label", caption = label("batch-inputs")}
    local right = inputs.add{type = "table", column_count = 4}
    for i = 1, batches.input_limit do
      right.add{type = "choose-elem-button", elem_type = "item", item = batch.inputs[i],
        tags = {batch = index, input_slot = i}}
    end
  end
  local add = frame.add{type = "button", caption = label("add-batch"), tags = {batch_action = "add"}}
  add.enabled = #entry.batches < batches.limit
  M.refresh(frame, entry)
end

local tile_prefix = "stock_recipe_sort_tile_"
function M.clear_sort(player)
  for i = 1, batches.target_limit do
    local tile = player.gui.screen[tile_prefix .. i]
    if tile then tile.destroy() end
  end
end

function M.sort_view(player, frame, batch, index, resolve)
  M.clear_sort(player)
  frame.clear()
  frame.auto_center = false
  frame.style.size = {308, 222}
  local scale = player.display_scale
  local x = math.floor((player.display_resolution.width - 308 * scale) / 2)
  local y = math.floor((player.display_resolution.height - 222 * scale) / 2)
  frame.location = {x, y}
  frame.add{type = "label", caption = label("sort-help")}
  frame.add{type = "empty-widget"}.style.height = 115
  frame.add{type = "button", caption = label("sort-done"), tags = {batch_action = "done"}}
  for i = 1, batches.target_limit do
    local tile = player.gui.screen.add{type = "frame", name = tile_prefix .. i,
      tags = {sort_slot = i, batch = index, controller = frame.tags.controller}}
    tile.style.size = {50, 50}
    tile.style.padding = 3
    local name = resolve(batch.targets[i])
    local handle = tile.add{type = "flow"}
    handle.drag_target = tile
    local icon = handle.add{type = "sprite", sprite = name and "recipe/" .. name or nil}
    icon.style.size = {42, 42}
    icon.ignored_by_interaction = true
    tile.location = {x + (18 + (i-1)%4 * 60)*scale, y + (53 + math.floor((i-1)/4)*56)*scale}
  end
end

function M.drop_slot(player, frame, tile)
  local scale = player.display_scale
  local col = math.floor(((tile.location.x - frame.location.x)/scale - 18)/60 + 0.5)
  local row = math.floor(((tile.location.y - frame.location.y)/scale - 53)/56 + 0.5)
  if col >= 0 and col < 4 and row >= 0 and row < 2 then return row*4 + col + 1 end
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
