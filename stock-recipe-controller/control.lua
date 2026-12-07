-- 运行阶段入口：接 Factorio 事件、管理各台运算器的状态和面板、读绿线并写红线。
-- 补货决策交给 planner.lua；这里负责把游戏对象转换成它需要的数据。
local name = "stock-recipe-controller"
local panel = "stock_recipe_controller_panel"
local max_quantity = 2147483647
local green = defines.wire_connector_id.circuit_green
local event = defines.events
local recipe_cache = {}

-- 库存按产物计数，配方的原料可以是流体。
local function supported(recipe, categories)
  if not recipe.enabled or recipe.hidden then return false end
  for category in pairs(categories) do
    if recipe.has_category(category) then
      return true
    end
  end
  return false
end

-- 按阵营缓存「物品 → 候选配方」，因为解锁状态可能因阵营而异。
-- 平时复用索引，不必每次读取库存都遍历整个配方表。
local function get_recipes(force)
  if recipe_cache[force.index] then return recipe_cache[force.index] end
  local categories = {}
  for _, machine in ipairs({"assembling-machine-3", "foundry"}) do
    local prototype = prototypes.entity[machine]
    if prototype then
      for category in pairs(prototype.crafting_categories) do categories[category] = true end
    end
  end
  local result, by_recipe, choices = {}, {}, {}

  for _, recipe in pairs(force.recipes) do
    if supported(recipe, categories) then
      for _, product in ipairs(recipe.products) do
        if product.type == "item" and product.amount and product.amount > 0
          and (product.probability or 1) == 1 then
          local item = product.name
          choices[item] = choices[item] or {}
          choices[item][recipe.name] = true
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

  local catalog = {by_item = result, by_recipe = by_recipe, choices = choices}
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
  entry = {entity = entity, rows = {{low = 100, high = 200}}, revision = 1}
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
  local goal, count
  local recipe, stock = nil, {}
  if network then
    for _, signal in ipairs(network.signals or {}) do
      local id = signal.signal
      -- 普通物品信号可能省略 type；高品质和配方信号不计入库存。
      if (not id.type or id.type == "item") and (not id.quality or id.quality == "normal") then
        stock[id.name] = math.max(0, signal.count)

      end
    end
  end
  local catalog = get_recipes(entity.force)
  -- Preserve the old version's in-flight target when upgrading between thresholds.
  if entry.current then entry.current.active = true end
  entry.current = nil
  if network then
    for _, row in ipairs(entry.rows) do
      local have = stock[row.item] or 0
      local option = catalog.by_item[row.item]
      if row.recipe then
        local choices = catalog.choices[row.item]
        option = choices and choices[row.recipe] and catalog.by_recipe[row.recipe]
      end
      if not option or row.low <= 0 or row.high < row.low or have >= row.high then
        row.active = false
      elseif have < row.low then
        row.active = true
      end
      if row.active and not recipe then
        recipe, goal, count, entry.current = option.name, row.high, have, row
      end
    end
  end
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
    if entry.batches then
      local catalog = get_recipes(entry.entity.force)
      entry.rows = {}
      for _, batch in ipairs(entry.batches) do
        for slot = 1, 8 do
          local target = batch.targets[slot]
          if target then
            local option = target.recipe and catalog.by_recipe[target.recipe]
            local proto = target.recipe and prototypes.recipe[target.recipe]
            local item = target.item or (option and option.item) or
              (proto and proto.main_product and proto.main_product.name)
            if not item and proto then
              for _, product in ipairs(proto.products) do
                if product.type == "item" then item = product.name; break end
              end
            end
            local row = {item = item, recipe = target.recipe, low = batch.low, high = batch.high}
            entry.rows[#entry.rows + 1] = row
            if entry.active_batch == batch and entry.active_slot == slot then entry.current = row end
          end
        end
      end
      entry.batches, entry.active_batch, entry.active_slot, entry.progress, entry.supply = nil,nil,nil,nil,nil
    end
    entry.rows = entry.rows or {}
    if #entry.rows == 0 then entry.rows[1] = {low=100, high=200} end
    entry.revision = entry.revision or 1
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

local function update_counts(frame, entry)
  local grid = frame.list_scroll.stock_rows
  local network = entry.entity.get_circuit_network(green)
  for i, row in ipairs(entry.rows) do
    local value = row.item and network and network.get_signal{type="item", name=row.item, quality="normal"} or 0
    local active = entry.output ~= nil and entry.current == row
    local slot = grid["item_" .. i]
    local style = active and "yellow_slot_button" or "slot_button"
    if slot.style.name ~= style then slot.style = style end
    grid["count_" .. i].caption = active and ("[color=255,215,90]" .. value .. "[/color]") or tostring(value)
    grid["state_" .. i].caption = active and {"", "[color=255,215,90]", {"stock-recipe-controller.running"}, "[/color]"} or ""
  end
end

local function open_settings(player, entry)
  local old = player.gui.screen[panel]
  if old then old.destroy() end
  local frame = player.gui.screen.add{type="frame", name=panel, direction="vertical",
    caption={"entity-name." .. name}, tags={controller=entry.entity.unit_number, revision=entry.revision}}
  local scroll = frame.add{type="scroll-pane", name="list_scroll"}
  scroll.style.maximal_height = math.max(120, math.min(600, player.display_resolution.height / player.display_scale - 180))
  local catalog = get_recipes(entry.entity.force)
  local grid = scroll.add{type="table", name="stock_rows", column_count=7}
  for _, key in ipairs({"item","output-recipe","low","high","on-hand","state","order"}) do
    grid.add{type="label", caption={"stock-recipe-controller." .. key}}
  end
  for i, row in ipairs(entry.rows) do
    grid.add{type="choose-elem-button", name="item_"..i, elem_type="item", item=row.item, tags={row=i, field="item"}}
    local names, labels = {}, {{"stock-recipe-controller.auto-recipe"}}
    for recipe_name in pairs(catalog.choices[row.item] or {}) do names[#names+1] = recipe_name end
    if row.recipe and not (catalog.choices[row.item] or {})[row.recipe] then names[#names+1] = row.recipe end
    table.sort(names)
    local selected = 1
    for n, recipe_name in ipairs(names) do
      local proto = prototypes.recipe[recipe_name]
      labels[n+1] = proto and proto.localised_name or recipe_name
      if row.recipe == recipe_name then selected = n+1 end
    end
    local picker = grid.add{type="drop-down", name="recipe_"..i, items=labels, selected_index=selected,
      tooltip={"stock-recipe-controller.recipe-help"}, tags={row=i, field="recipe", names=names}}
    picker.enabled = #names > 0
    for _, key in ipairs({"low","high"}) do
      local field = grid.add{type="textfield", numeric=true, allow_negative=false, allow_decimal=false,
        text=tostring(row[key]), tags={row=i, field=key}}
      field.style.width = 90
    end
    grid.add{type="label", name="count_"..i}.style.width = 90
    grid.add{type="label", name="state_"..i}.style.width = 70
    local actions = grid.add{type="flow"}
    for _, spec in ipairs({{"↑","up"},{"↓","down"},{"×","remove"}}) do
      local button = actions.add{type="button", caption=spec[1], tags={row=i, action=spec[2]}}
      button.style.padding = 0
      button.style.size = {26,26}
      button.enabled = not ((spec[2]=="up" and i==1) or (spec[2]=="down" and i==#entry.rows))
    end
  end
  frame.add{type="button", caption={"stock-recipe-controller.add-item"}, tags={action="add"}}
  frame.force_auto_center()
  player.opened = frame
  update_counts(frame, entry)
end

local function context(e)
  local element = e.element
  if not element or not element.valid then return end
  local frame = element
  while frame and frame.name ~= panel do frame = frame.parent end
  if not frame then return end
  local entry = storage.controllers[frame.tags.controller]
  if not entry or not entry.entity.valid then frame.destroy(); return end
  local player = game.get_player(e.player_index)
  if entry.revision ~= frame.tags.revision then open_settings(player, entry); return end
  return entry, player, element.tags
end

script.on_event(event.on_gui_opened,function(e)
  local entry = register(e.entity)
  if entry then open_settings(game.get_player(e.player_index), entry) end
end)
script.on_event(event.on_gui_closed,function(e)
  if e.element and e.element.valid and e.element.name == panel then e.element.destroy() end
end)
script.on_event(event.on_gui_elem_changed,function(e)
  local entry,player,tags = context(e)
  if not entry then return end
  local chosen = e.element.elem_value
  if tags.field ~= "item" then return end
  for i, other in ipairs(entry.rows) do
    if chosen and i ~= tags.row and other.item == chosen then
      player.print({"stock-recipe-controller.duplicate-item"})
      open_settings(player,entry)
      return
    end
  end
  local row = entry.rows[tags.row]
  row.item,row.recipe,row.active = chosen,nil,false
  if entry.current == row then entry.current=nil end
  entry.revision = entry.revision + 1
  open_settings(player,entry)
end)
script.on_event(event.on_gui_selection_state_changed,function(e)
  local entry,player,tags = context(e)
  if not entry or tags.field ~= "recipe" then return end
  local row = entry.rows[tags.row]
  local chosen = tags.names[e.element.selected_index-1]
  local choices = get_recipes(entry.entity.force).choices[row.item]
  if not chosen or (choices and choices[chosen]) then row.recipe = chosen end
  entry.revision = entry.revision + 1
  open_settings(player,entry)
end)
script.on_event(event.on_gui_text_changed,function(e)
  local entry,_,tags = context(e)
  if not entry or (tags.field ~= "low" and tags.field ~= "high") then return end
  local value = tonumber(e.element.text)
  if value then
    local bounded = math.min(max_quantity, math.max(0, math.floor(value)))
    entry.rows[tags.row][tags.field] = bounded
    if bounded ~= value then e.element.text=tostring(bounded) end
  end
end)
script.on_event(event.on_gui_click,function(e)
  local entry,player,tags = context(e)
  if not entry or not tags.action then return end
  local rows, i = entry.rows, tags.row
  if tags.action == "add" then
    local previous = rows[#rows]
    rows[#rows+1] = {low=previous and previous.low or 100, high=previous and previous.high or 200}
  elseif tags.action == "remove" then
    if entry.current == rows[i] then entry.current=nil end
    table.remove(rows,i)
  else
    local j = i + (tags.action=="up" and -1 or 1)
    if not rows[j] then return end
    rows[i],rows[j] = rows[j],rows[i]
  end
  entry.revision = entry.revision + 1
  open_settings(player,entry)
end)
script.on_nth_tick(20,function()
  for id,entry in pairs(storage.controllers) do
    if entry.entity.valid then refresh(entry) else storage.controllers[id]=nil end
  end
  for _,player in pairs(game.connected_players) do
    local frame=player.gui.screen[panel]
    if frame then
      local entry=storage.controllers[frame.tags.controller]
      if not entry then frame.destroy()
      elseif frame.tags.revision ~= entry.revision then open_settings(player,entry)
      else update_counts(frame,entry) end
    end
  end
end)
