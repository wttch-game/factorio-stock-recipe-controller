-- 只追加到临时 Mod 的 control.lua，不应安装到正常存档。
-- 测试对照：只摆供电和信号源、原版五器件锁存链、库存补货 Mod。
local mode, units, n = "__MODE__", __UNITS__, __COUNT__
local w=defines.wire_connector_id
local rg={red=false,green=true}
local rr={red=true,green=false}
local function sig(type,name) return {type=type,name=name,quality="normal"} end
local B=sig("item","transport-belt")
local G=sig("item","iron-gear-wheel")
local P=sig("item","iron-plate")
local L=sig("virtual","signal-L")
local E=sig("virtual","signal-E")
local function ent(s,n,x,y)
  return assert(s.create_entity{name=n,position={x,y},force="player"},n.." "..x..","..y)
end
local function wire(a,ai,b,bi) assert(a.get_wire_connector(ai,true).connect_to(b.get_wire_connector(bi,true))) end
-- 绿线读库存；本路红线总线携带锁存状态 L 与齿轮折算量 E。
local function c(signal,comp,k,net,merge)
  return {first_signal=signal,comparator=comp,constant=k,first_signal_networks=net,compare_type=merge or "and"}
end
local function dcfg(e,conditions,out)
  e.get_or_create_control_behavior().parameters={
     conditions=conditions,outputs={{signal=out,constant=1,copy_count_from_input=false}}
  }
end
local function acfg(e,signal,mult)
  e.get_or_create_control_behavior().parameters={
    first_signal=signal,second_constant=mult,operation="*",output_signal=E,first_signal_networks=rg
  }
end
script.on_init(function()
  initialize()
  local s=game.surfaces[1]
  local height=math.ceil(units/20)*8
  s.request_to_generate_chunks({80,height/2},4)
  s.force_generate_chunk_requests()
  local tiles={}
  for x=-5,160 do for y=-5,height do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  s.set_tiles(tiles)
  for _,e in ipairs(s.find_entities_filtered{area={{-5,-5},{160,height}},type={"tree","resource","cliff","simple-entity","fish"}}) do e.destroy() end
  local f=game.forces.player
  f.recipes["iron-gear-wheel"].enabled=true
  f.recipes["transport-belt"].enabled=true
  storage.cmp={}
  local power=ent(s,"electric-energy-interface",3,-3)
  power.electric_buffer_size=100000000
  power.power_production=100000000
  for i=0,units-1 do
    local x=(i%20)*8
    local y=math.floor(i/20)*8
    ent(s,"substation",x+3,y+3)
    local src=ent(s,"constant-combinator",x,y)
    local sk=ent(s,"constant-combinator",x+6,y)
    local sc=src.get_or_create_control_behavior()
    sc.enabled=true
    local section=sc.get_section(1) or sc.add_section()
    local nodes={}
    if mode=="native" then
       local a1=ent(s,"arithmetic-combinator",x+1,y)
       local a2=ent(s,"arithmetic-combinator",x+2,y)
       local l=ent(s,"decider-combinator",x+3,y)
       local g=ent(s,"decider-combinator",x+4,y)
       local b=ent(s,"decider-combinator",x+5,y)
       nodes={a1,a2,l,g,b}
       for _,v in ipairs(nodes) do wire(src,w.circuit_green,v,w.combinator_input_green) end
       for _,v in ipairs({a1,a2,l}) do wire(v,w.combinator_output_red,l,w.combinator_input_red) end
       for _,v in ipairs({g,b}) do
          wire(l,w.combinator_input_red,v,w.combinator_input_red)
          wire(v,w.combinator_output_red,sk,w.circuit_red)
       end
       acfg(a1,G,2); acfg(a2,B,1)
       -- 低于 100 启动；L 从红线反馈，回升到 400 之前保持补货状态。
       dcfg(l,{c(B,"<",100,rg),c(L,">",0,rr,"or"),c(B,"<",400,rg)},L)
       -- 一次传送带配方产出 2 件、消耗 1 个齿轮。
       -- E = 当前传送带 + 齿轮 × 2；不足 400 且有铁板时优先做齿轮。
       dcfg(g,{c(L,">",0,rr),c(E,"<",400,rr),c(P,">",1,rg)},sig("recipe","iron-gear-wheel"))
       dcfg(b,{c(L,">",0,rr),c(G,">",0,rg),c(P,">",0,rg),c(E,">",399,rr),
               c(L,">",0,rr,"or"),c(G,">",0,rg),c(P,"=",1,rg)},sig("recipe","transport-belt"))
    elseif mode=="mod" then
       local ctrl=ent(s,"stock-recipe-controller",x+3,y)
       wire(src,w.circuit_green,ctrl,w.circuit_green)
       wire(ctrl,w.circuit_red,sk,w.circuit_red)
       register(ctrl).batches[1] = {low=100,high=400,targets={{recipe="transport-belt"}},inputs={}}
    end
    storage.cmp[#storage.cmp+1]={network=sk,source=src,section=section,nodes=nodes}
  end
end)
local function set_inputs(belts,gears)
  local extra={"copper-plate","plastic-bar","stone","steel-plate","coal"}
  local filters={{value=B,min=belts},{value=G,min=gears},{value=P,min=1000}}
  for i=1,n-3 do filters[#filters+1]={value=sig("item",extra[i]),min=500} end
  for _,v in ipairs(storage.cmp) do v.section.filters=filters end
end
-- 检查每一路，而不是只抽查第一台。没选配方时红线必须清空。
local function verify(expected)
  for i,v in ipairs(storage.cmp) do
    for _,node in ipairs(v.nodes) do assert(node.energy>0,"no power "..i) end
    local net=v.network.get_circuit_network(w.circuit_red)
    local signals=net and net.signals or {}
    if i==1 and #signals~=(expected and 1 or 0) then local iv=v.source.get_circuit_network(w.circuit_green); log("D "..game.tick.." "..serpent.line({filters=v.section.filters,active=v.section.active,cs=v.source.get_or_create_control_behavior().enabled,net=iv and iv.signals})) end
    assert(#signals==(expected and 1 or 0),"count "..i.." "..serpent.line(signals))
    if expected then assert(signals[1].signal.type=="recipe" and signals[1].signal.name==expected and signals[1].count==1) end
  end
end
script.on_event(defines.events.on_tick,function(e)
  local t=e.tick
  -- 各次切换之间留 60 tick，给两种实现足够时间稳定，再开始计时采样。
  if t==1 then set_inputs(99,1)
  elseif t==61 then verify(mode~="baseline" and "iron-gear-wheel" or nil); set_inputs(250,200)
  elseif t==121 then verify(mode~="baseline" and "transport-belt" or nil); set_inputs(400,200)
  elseif t==181 then verify(nil); set_inputs(250,200)
  elseif t==241 then verify(nil); set_inputs(99,1)
  elseif t==301 then
    verify(mode~="baseline" and "iron-gear-wheel" or nil)
    log("VERIFIED "..mode.." x"..units.." signals "..n.." five states")
    script.on_event(defines.events.on_tick,nil)
  end
end)
