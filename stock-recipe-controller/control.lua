-- 运行阶段入口：接 Factorio 事件、管理各台运算器的状态和面板、读绿线并写红线。
-- 补货决策交给 planner.lua；这里负责把游戏对象转换成它需要的数据。
local planner = require("planner")
local batches = require("batches")
local batch_gui = require("batch_gui")
local name = "stock-recipe-controller"
local panel = "stock_recipe_controller_panel"
local row_count = 16
local external_count = 8
local max_quantity = 2147483647
local green = defines.wire_connector_id.circuit_green
local event = defines.events
local recipe_cache = {}

-- 只考虑阵营已解锁、未隐藏、组装机 3 支持的配方。
-- 流体不在本插件的库存输入范围内，因此含流体原料的配方不参与补货。
local function supported(recipe, categories)
  if not recipe.enabled or recipe.hidden then return false end
  for category in pairs(categories) do
    if recipe.has_category(category) then
      for _, ingredient in ipairs(recipe.ingredients) do
        if ingredient.type ~= "item" then return false end
      end
      return true
    end
  end
  return false
end

-- 按阵营缓存「物品 → 候选配方」，因为解锁状态可能因阵营而异。
-- 平时复用索引，不必每次读取库存都遍历整个配方表。
local function get_recipes(force)
  if recipe_cache[force.index] then return recipe_cache[force.index] end
  local categories = prototypes.entity["assembling-machine-3"].crafting_categories
  local result, by_recipe = {}, {}

  for _, recipe in pairs(force.recipes) do
    if supported(recipe, categories) then
      for _, product in ipairs(recipe.products) do
        if product.type == "item" and product.amount and product.amount > 0
          and (product.probability or 1) == 1 then
          local item = product.name
          local main = recipe.prototype.main_product
          -- 同一种物品优先用同名配方，其次用以它为主要产物的配方。
          -- 同级按配方名排序，避免遍历顺序改变选择结果。
          local rank = recipe.name == item and 2 or (main and main.name == item and 1 or 0)
          local option = {name = recipe.name, item = item, yield = product.amount,
            ingredients = recipe.ingredients, rank = rank}
          local previous = result[item]
          if not previous or rank > previous.rank or (rank == previous.rank and recipe.name < previous.name) then
            result[item] = option
          end
          local selected = by_recipe[recipe.name]
          local score = main and main.name == item and 2 or (recipe.name == item and 1 or 0)
          if not selected or score > selected.product_score
            or (score == selected.product_score and item < selected.item) then
            option.product_score = score
            by_recipe[recipe.name] = option
          end
        end
      end
    end
  end

  local catalog = {by_item = result, by_recipe = by_recipe}
  recipe_cache[force.index] = catalog
  return catalog
end

-- 按实体编号保存阈值、外供槽位和当前输出。同一台机器重复打开面板时复用状态，
-- 不会把已经配置好的补货目标重置。
local function register(entity)
  if not entity or not entity.valid or entity.name ~= name then return end
  local id = entity.unit_number
  local entry = storage.controllers[id]
  if entry then return entry end
  entry = {entity = entity, batches = {batches.new()}}
  storage.controllers[id] = entry
  local behavior = entity.get_or_create_control_behavior()
  -- 配置输出的目标是红线；库存快照只从绿线读取。下面仍按信号类型过滤输入。
  behavior.output_networks = {red = true, green = false}
  return entry
end

local function refresh(entry)
  local entity = entry.entity
  local behavior = entity.get_or_create_control_behavior()
  local network = entity.get_circuit_network(green)
  local goal, count, row_target
  local recipe, stock, has_stock = nil, {}, false
  if network then
    for _, signal in ipairs(network.signals or {}) do
      local id = signal.signal
      -- 普通物品信号可能省略 type；高品质和配方信号不计入库存。
      if (not id.type or id.type == "item") and (not id.quality or id.quality == "normal") then
        stock[id.name] = math.max(0, signal.count)
        if signal.count > 0 then has_stock = true end
      end
    end
  end
  if entry.batches then
    if not network then entry.progress = nil end
    if network and #entry.batches > 0 then
      local catalog = get_recipes(entity.force)
      recipe = batches.select(entry, stock, catalog.by_item, catalog.by_recipe, planner.next_recipe)
    end
    if recipe and entry.progress then
      local current = entry.progress.supply or entry.progress
      goal, count = current.goal, current.count
    end
    -- 断线时清空输出，但不断开当前批次的锁存；接回后从该批继续。
  else
    -- 旧配置装不进八批或四入料槽时，保留旧面板和 1.2.5 的运行方式。
    local recipes = get_recipes(entity.force).by_item
    if has_stock then recipe, row_target = planner.select(entry.rows, stock, recipes, entry.external) end
    if not recipe then
      for _, row in ipairs(entry.rows) do
        if row.item and row.low > 0 and row.high >= row.low and (not has_stock or row.active) and recipes[row.item] then
          recipe, row_target = recipes[row.item].name, row
          break
        end
      end
    end
  end

  if row_target then goal, count = row_target.high, stock[row_target.item] or 0 end
  if entry.output == recipe and entry.output_goal == goal and entry.output_count == count then return end
  local filters = {}
  if recipe then
    filters[1] = {value = {type = "recipe", name = recipe, quality = "normal"}, min = 1}
    if goal then
      filters[2] = {value = {type = "virtual", name = "signal-T", quality = "normal"}, min = math.min(goal, max_quantity)}
      filters[3] = {value = {type = "virtual", name = "signal-C", quality = "normal"}, min = count}
    end
  end
  local section = behavior.get_section(1) or behavior.add_section()
  section.filters = filters
  entry.output, entry.output_goal, entry.output_count = recipe, goal, count
end

-- 可无损分组的旧配置自动升级；超出容量的机器保留原配置与面板。
-- 如果阵营在安装 Mod 前就研究完了电路网络，这里补上运算器配方的解锁。
local function initialize()
  storage.controllers = storage.controllers or {}
  for _, entry in pairs(storage.controllers) do
    if not entry.batches then
      entry.external = entry.external or {}
      entry.rows = entry.rows or {}
      entry.batches, entry.active_batch = batches.migrate(entry.rows, entry.external)
      if entry.batches then
        entry.rows, entry.external = nil, nil
      else
        for i = #entry.rows + 1, row_count do entry.rows[i] = {low = 0, high = 0} end
      end
    end
  end
  for _, player in pairs(game.players) do
    local old = player.gui.screen[panel]
    if old then old.destroy() end
  end
  recipe_cache = {}
  for _, force in pairs(game.forces) do
    if force.technologies["circuit-network"].researched then force.recipes[name].enabled = true end
  end
end

script.on_init(initialize)
script.on_configuration_changed(initialize)
-- 研究完成、撤销或阵营重置，都可能改变可用配方；下次需要时重新建索引。
script.on_event({event.on_research_finished, event.on_research_reversed, event.on_force_reset}, function()
  recipe_cache = {}
end)
script.on_event({
  event.on_built_entity, event.on_robot_built_entity, event.on_space_platform_built_entity,
  event.script_raised_built, event.script_raised_revive
}, function(e) register(e.entity) end)

-- 每 20 个游戏 tick 刷新一次，不要求玩家打开界面。被拆除的实体在这里移出追踪。
script.on_nth_tick(20, function()
  for id, entry in pairs(storage.controllers) do
    if entry.entity.valid then
      refresh(entry)
    else
      storage.controllers[id] = nil
    end
  end
  for _, player in pairs(game.connected_players) do
    local frame = player.gui.screen[panel]
    if frame and frame.batch_progress then
      local entry = storage.controllers[frame.tags.controller]
      if entry and entry.batches then batch_gui.refresh(frame, entry) end
    end
  end
end)


-- 面板根据实体保存的配置重建；tags 记录机器编号、行号与字段，供事件回写对应数据。
local function open_settings(player, entry)
  player.opened = nil
  local old = player.gui.screen[panel]
  if old then old.destroy() end

  local frame = player.gui.screen.add{
    type = "frame", name = panel, direction = "vertical", caption = {"entity-name." .. name},
    tags = {controller = entry.entity.unit_number}
  }
  frame.auto_center = true
  frame.add{type = "label", caption = {"stock-recipe-controller.wiring"}}
  local scroll = frame.add{type = "scroll-pane", name = "batch_scroll"}
  scroll.style.maximal_height = math.max(120, math.min(540, player.display_resolution.height / player.display_scale - 250))
  if entry.batches then
    local catalog = get_recipes(entry.entity.force)
    batch_gui.render(scroll, frame, entry, function(target)
      if not target then return end
      if target.recipe and prototypes.recipe[target.recipe] then return target.recipe end
      local option = batches.resolve(target, catalog.by_item, catalog.by_recipe)
      return option and option.name
    end)
    frame.add{type = "button", name = "close", caption = {"stock-recipe-controller.close"}}
    player.opened = frame
    return
  end
  frame.add{type = "label", caption = {"stock-recipe-controller.legacy-batches"}}
  local grid = scroll.add{type = "table", name = "settings", column_count = 5}
  for _, key in ipairs({"priority", "item", "low", "high", "order"}) do
    grid.add{type = "label", caption = {"stock-recipe-controller." .. key}}
  end
  for index, row in ipairs(entry.rows) do
    grid.add{type = "label", caption = tostring(index)}
    grid.add{type = "choose-elem-button", elem_type = "item", item = row.item, tags = {row = index}}
    for _, key in ipairs({"low", "high"}) do
      local quantity = grid.add{type = "flow", name = "quantity_" .. index .. "_" .. key, direction = "horizontal"}
      local field = quantity.add{
        type = "textfield", name = "quantity_text", text = tostring(row[key]), numeric = true,
        allow_decimal = false, allow_negative = false, tags = {row = index, field = key}
      }
      field.style.width = 95
    end
    local order = grid.add{type = "flow", name = "row_order_" .. index, direction = "horizontal"}
    local up = order.add{type = "button", caption = "↑", tags = {row = index, move = -1}}
    local down = order.add{type = "button", caption = "↓", tags = {row = index, move = 1}}
    up.enabled = index > 1
    down.enabled = index < #entry.rows
  end
  frame.add{type = "label", caption = {"stock-recipe-controller.external"}}
  local external = frame.add{type = "table", name = "external_items", column_count = 8}
  for index = 1, external_count do
    external.add{
      type = "choose-elem-button", elem_type = "item", item = entry.external[index],
      tags = {external_slot = index}
    }
  end
  frame.add{type = "button", name = "close", caption = {"stock-recipe-controller.close"}}
  player.opened = frame
end

script.on_event(event.on_gui_opened, function(e)
  local entry = register(e.entity)
  if entry then open_settings(game.get_player(e.player_index), entry) end
end)

local function gui_entry(frame)
  if not frame or frame.name ~= panel then return end
  local entry = storage.controllers[frame.tags.controller]
  if entry and entry.entity.valid then return entry end
end

-- 物品选择控件直接在表格里；滑块和数字框则多包了一层，先找到所属表格再定位目标行。
local function gui_row(element, nested)
  if not element.valid then return end
  local grid = element.parent
  if nested and grid then grid = grid.parent end
  if not grid or grid.name ~= "settings" then return end
  local entry = gui_entry(grid.parent.parent)
  if entry then return entry.rows[element.tags.row] end
end

local function batch_entry(element)
  local node = element
  while node and node.valid do
    if node.name == panel then
      local entry = gui_entry(node)
      return entry and entry.batches and entry or nil
    end
    node = node.parent
  end
end

script.on_event(event.on_gui_elem_changed, function(e)
  local element = e.element
  if not element.valid then return end
  local tags = element.tags
  if tags.batch then
    local entry = batch_entry(element)
    local batch = entry and entry.batches[tags.batch]
    if batch then entry.supply = nil end
    if batch and tags.target_slot then
      local value = element.elem_value
      batch.targets[tags.target_slot] = value and {recipe = type(value) == "string" and value or value.name} or nil
    elseif batch and tags.input_slot then
      batch.inputs[tags.input_slot] = element.elem_value
    end
    return
  end
  local group = element.parent
  if group and group.name == "external_items" then
    local entry = gui_entry(group.parent)
    if entry then entry.external[element.tags.external_slot] = element.elem_value end
    return
  end
  local row = gui_row(element)
  if row then
    -- 换成另一种目标物品时清掉旧的补货状态，下一轮按新物品库存重新判定。
    row.item = e.element.elem_value
    row.active = false
  end
end)

script.on_event(event.on_gui_text_changed, function(e)
  local element = e.element
  if not element.valid then return end
  local tags = element.tags
  if tags.batch and tags.threshold then
    local entry = batch_entry(element)
    local batch = entry and entry.batches[tags.batch]
    local n = tonumber(element.text)
    if batch and n then
      local value = math.min(max_quantity, math.max(0, math.floor(n)))
      batch[tags.threshold] = value
      if value ~= n then element.text = tostring(value) end
    end
    return
  end
  if element.name ~= "quantity_text" then return end
  local row = gui_row(element, true)
  local quantity = tonumber(element.text)
  if row and quantity then
    -- 手填值限制到合法整数区间。输入尚未形成数字时不覆盖已有配置。
    quantity = math.min(max_quantity, math.max(0, math.floor(quantity)))
    row[element.tags.field] = quantity
    if tonumber(element.text) ~= quantity then element.text = tostring(quantity) end
  end
end)


script.on_event(event.on_gui_click, function(e)
  local element = e.element
  if not element.valid or not element.parent then return end
  local group = element.parent
  if element.name == "close" and group.name == panel then
    group.destroy()
    return
  end
  local tags = element.tags
  if tags.batch_action then
    local entry = batch_entry(element)
    if not entry then return end
    local list, index = entry.batches, tags.batch
    if tags.batch_action == "add" and #list < batches.limit then
      list[#list + 1] = batches.new()
    elseif list[index] and tags.batch_action == "remove" then
      if entry.active_batch == list[index] then entry.active_batch = nil end
      table.remove(list, index)
    elseif list[index] and (tags.batch_action == "up" or tags.batch_action == "down") then
      local other = index + (tags.batch_action == "up" and -1 or 1)
      if not list[other] then return end
      list[index], list[other] = list[other], list[index]
    else return end
    entry.supply = nil
    open_settings(game.get_player(e.player_index), entry)
    return
  end
  local grid = group.parent
  if not grid or grid.name ~= "settings" or not element.tags.move then return end
  local entry = gui_entry(grid.parent.parent)
  if entry then
    local index = element.tags.row
    local other = index + element.tags.move
    if entry.rows[index] and entry.rows[other] then
      -- 列表顺序就是优先级；交换的是整行，阈值和补货状态跟着目标一起移动。
      entry.rows[index], entry.rows[other] = entry.rows[other], entry.rows[index]
      open_settings(game.get_player(e.player_index), entry)
    end
  end
end)

script.on_event(event.on_gui_closed, function(e)
  local element = e.element
  if element and element.valid and element.name == panel then element.destroy() end
end)
