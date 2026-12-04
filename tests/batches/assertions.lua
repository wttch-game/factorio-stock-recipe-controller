local b = require("batches")
local p = require("planner")
local function item(name, amount) return {name=name, amount=amount} end
local function recipe(name, output, count, ingredients)
  return {name=name,item=output,yield=count,ingredients=ingredients}
end
local belt = recipe("transport-belt", "transport-belt", 2, {item("gear",1),item("plate",1)})
local alt = recipe("alternate-belt", "transport-belt", 2, {item("plate",1)})
local gear = recipe("gear","gear",1,{item("plate",2)})
local circuit = recipe("circuit","circuit",1,{item("plate",1)})
local items = {["transport-belt"]=belt,gear=gear,circuit=circuit}
local recipes = {["transport-belt"]=belt,["alternate-belt"]=alt,gear=gear,circuit=circuit}
local a,d = b.new(100,200), b.new(10,40)
a.targets[1] = {recipe="transport-belt"}
d.targets[1] = {recipe="circuit"}
local state = {batches={a,d}}
local function expect(stock, want, locked)
  local got = b.select(state,stock,items,recipes,p.next_recipe)
  assert(got == want, "recipe "..tostring(got).." expected "..tostring(want))
  assert(state.active_batch == locked, "wrong active batch")
end
expect({["transport-belt"]=99,circuit=1,plate=300}, "gear", a)
expect({["transport-belt"]=150,circuit=1,gear=100,plate=300}, "transport-belt", a)
expect({["transport-belt"]=150,circuit=1,gear=100}, "transport-belt", a)
expect({["transport-belt"]=200,circuit=1,plate=300}, "circuit", d)
expect({["transport-belt"]=99,circuit=20,plate=300}, "circuit", d)
expect({["transport-belt"]=99,circuit=40,plate=300}, "gear", a)
a.inputs[4] = "gear"
expect({["transport-belt"]=99,circuit=40,plate=300}, "transport-belt", a)
a.targets[1] = {recipe="alternate-belt"}
expect({["transport-belt"]=99,circuit=40,plate=300}, "alternate-belt", a)
a.targets[8] = {recipe="gear"}
expect({["transport-belt"]=200,circuit=40,plate=300}, "gear", a)
expect({["transport-belt"]=200,circuit=40,gear=200,plate=300}, nil, nil)
local converted, active = b.migrate({{item="gear",low=5,high=9,active=true},
  {item="plate",low=5,high=9},{item="circuit",low=10,high=40}}, {[3]="ore"})
assert(#converted==2 and #converted[1].targets==2 and active==converted[1]
  and converted[2].inputs[1]=="ore")
local too_many = {}
for i=1,9 do too_many[i]={item="gear",low=i,high=i+10} end
assert(not b.migrate(too_many, {}))
assert(not b.migrate({}, {"a","b","c","d","e"}))
log("BATCH ASSERTIONS PASS")
-- 首批两种材料都已达上限，第二批启动后只回补它实际缺的齿轮。
local early, later = b.new(10,200), b.new(100,200)
early.targets[1], early.targets[2] = {recipe="circuit"}, {recipe="gear"}
later.targets[1], later.inputs[1] = {recipe="transport-belt"}, "gear"
state = {batches={early,later}}
expect({["transport-belt"]=99,circuit=200,gear=200,plate=500},"transport-belt",later)
expect({["transport-belt"]=150,circuit=0,gear=10,plate=500},"gear",later)
assert(state.supply and state.supply.goal==200)
expect({["transport-belt"]=150,circuit=0,gear=100,plate=500},"gear",later)
expect({["transport-belt"]=150,circuit=0,gear=200,plate=500},"transport-belt",later)
assert(not state.supply)
expect({["transport-belt"]=200,circuit=0,gear=200,plate=500},"circuit",early)
log("BATCH RETURN PASS")
