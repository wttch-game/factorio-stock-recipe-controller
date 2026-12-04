
-- This fixture is appended to the temporary control.lua used by the test runner.
local wire = defines.wire_connector_id
local function connect(a, b, color)
  assert(a.get_wire_connector(color, true).connect_to(b.get_wire_connector(color, true)))
end
local function fake_element(spec)
  local node = {style = {}, children = {}}
  for k,v in pairs(spec or {}) do if k ~= "style" then node[k] = v end end
  node.add = function(child)
    local value = fake_element(child)
    node.children[#node.children + 1] = value
    if child.name then node[child.name] = value end
    return value
  end
  return node
end
script.on_init(function()
  initialize()
  local s = game.surfaces[1]
  for x=-2,7 do for y=-2,2 do s.set_tiles{{name="grass-1",position={x,y}}} end end
  for _,e in ipairs(s.find_entities_filtered{area={{-2,-2},{7,2}},type={"tree","simple-entity","cliff"}}) do e.destroy() end
  local f = game.forces.player
  for _,r in ipairs({"transport-belt","iron-gear-wheel","electronic-circuit"}) do f.recipes[r].enabled=true end
  local function device(name, x) return assert(s.create_entity{name=name,position={x,0},force=f}) end
  local source, controller, sink = device("constant-combinator",0), device("stock-recipe-controller",2), device("constant-combinator",4)
  connect(source,controller,wire.circuit_green)
  connect(controller,sink,wire.circuit_red)
  local signal=source.get_or_create_control_behavior()
  signal.enabled=true
  local root = register(controller)
  local old, current = batches.new(10,200), batches.new(100,200)
  old.targets[1], old.targets[2]={recipe="electronic-circuit"},{recipe="iron-gear-wheel"}
  current.targets[1], current.inputs[1]={recipe="transport-belt"},"iron-gear-wheel"
  root.batches={old,current}
  storage.fixture={source=source,sink=sink,controller=controller,
    section=signal.get_section(1) or signal.add_section()}
end)
local function stock(belt, gear, circuit)
  local keys = {"transport-belt","iron-gear-wheel","electronic-circuit","iron-plate","copper-cable"}
  local values = {belt,gear,circuit,500,1000}
  local stock_signals={}
  for i,key in ipairs(keys) do stock_signals[i]={value={type="item",name=key,quality="normal"},min=values[i]} end
  storage.fixture.section.filters=stock_signals
end
local function verify(expected, index, supply)
  local fixture=storage.fixture
  local entry=storage.controllers[fixture.controller.unit_number]
  assert(entry.active_batch==(index and entry.batches[index] or nil))
  local red=fixture.sink.get_circuit_network(wire.circuit_red)
  local signals=red.signals or {}
  assert(#signals==(expected and 1 or 0))
  if expected then assert(signals[1].signal.name==expected and signals[1].signal.type=="recipe") end
  if supply then
    assert(entry.progress.item=="transport-belt")
    assert(entry.progress.supply.item=="iron-gear-wheel")
    assert(entry.progress.supply.goal==200)
  else
    assert(not (entry.progress and entry.progress.supply))
  end
  local frame=fake_element{tags={controller=fixture.controller.unit_number}}
  local scroll=frame.add{name="batch_scroll"}
  batch_gui.render(scroll,frame,entry,function(t) return t and t.recipe end)
  assert(scroll.batch_card_1.batch_grids.batch_recipes.batch_targets.column_count==4)
  assert(#scroll.batch_card_1.batch_grids.batch_recipes.batch_targets.children==8)
  assert(scroll.batch_card_1.batch_grids.children[2].children[2].column_count==2)
  assert(#scroll.batch_card_1.batch_grids.children[2].children[2].children==4)
  if index then
    assert(frame.tags.active_index==index and frame.tags.active_slot==1)
    assert(scroll["batch_card_"..index].batch_grids.batch_recipes.batch_targets.batch_slot_1.style=="yellow_slot_button")
  end
  if supply then assert(frame.batch_progress.caption[4][1]=="stock-recipe-controller.batch-supply") end
end
script.on_event(defines.events.on_tick,function(e)
  local t = e.tick
  if t==1 then stock(99,200,200)
  elseif t==45 then verify("transport-belt",2,false); stock(150,10,0)
  elseif t==85 then verify("iron-gear-wheel",2,true); stock(150,100,0)
  elseif t==125 then verify("iron-gear-wheel",2,true); stock(150,200,0)
  elseif t==165 then verify("transport-belt",2,false); stock(200,200,0)
  elseif t==205 then
    verify("electronic-circuit",1,false)
    log("BATCH CIRCUIT AND UI MODEL PASS")
    script.on_event(defines.events.on_tick,nil)
  end
end)
