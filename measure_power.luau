-- Запустить в режиме Edit в Studio. Использует отдельную копию сети.
local shared=game.ReplicatedStorage.Shared
local server=game.ServerScriptService.Server
local power=require(shared.PowerSpec)
local day=require(shared.DayCycle)
local planet=require(shared.PlanetSpec)
local source=server.PowerGrid:Clone()
local grid=require(source)
source:Destroy()
local up=Vector3.new(planet.spawnX,planet.spawnY,planet.spawnZ).Unit
local rot=CFrame.fromMatrix(Vector3.zero,up:Cross(Vector3.zAxis).Unit,up)
local parts,wires={},{}
for i,kind in {"Battery","Generator","Solar","Solar","WallLamp","CeilingLamp","StreetLamp","Roof"} do
	parts[i]={kind=kind,id=i,x=0,y=0,z=0,rotation=rot,level=1,ice=100}
	if i>1 then wires[i]={id=i,a=1,b=i,owner=1} end
end
local peak,low,dark,first,night,fail=0,1,0,nil,0,0
local start=(12-9)/24*day.LENGTH-(day.DAY+day.DUSK)/2
for t=0,day.LENGTH-1 do
	local state,domes=grid.step(parts,wires,1,start+t)
	if state[1].charge>=.99999 and not first then first=t end
	peak=math.max(peak,state[1].charge)
	if state[5].dark then dark+=1 end
	if t>day.DAY then
		low=math.min(low,state[1].charge)
		if not state[2].on or #domes~=1 then fail+=1 end
		if state[5].on then night+=1 end
	end
	assert(not state[5].on or state[5].dark)
end
assert(peak==1 and fail==0 and night>0 and first<day.DAY)
local single={[1]=parts[1],[2]=parts[2],[3]=parts[3],[4]=parts[4]}
local links={[2]=wires[2],[3]=wires[3],[4]=wires[4]}
parts[2].ice=100
for i=1,720 do grid.step(single,links,1,225) end
parts[2].ice=100
local seconds=0
for t=1,2500 do
	local s=grid.step({parts[1],parts[2]},{wires[2]},1,1125)
	if s[2].on then seconds+=1 end
end
assert(seconds==2400,seconds)
-- На малом заряде кислород важнее ламп. Плафон питается через стеклянную
-- крышу без отдельного провода. Снятие провода отключает обе крыши.
parts[9]={id=9,kind="Skylight",x=8,y=0,z=0,rotation=rot}
parts[6].host=9
wires[6]=nil
parts[2].ice=100
for i=1,10 do grid.step(parts,wires,1,225) end
local reserve=grid.step(parts,wires,1,1125)
assert(reserve[1].charge<power.RESERVE and reserve[2].on and reserve[1].reserve)
assert(not reserve[5].on and not reserve[6].on and not reserve[7].on and not reserve[8].on)
for i=1,50 do grid.step(parts,wires,1,225) end
local lit=grid.step(parts,wires,1,1125)
assert(lit[9].linked and lit[6].on and lit[8].on)
wires[8]=nil
local isolated=grid.step(parts,wires,1,1125)
assert(not isolated[9].linked and not isolated[6].on and not isolated[8].on and isolated[7].on)
return {fullSeconds=first,lowestAtNight=low,lightsSeconds=night,darkSeconds=dark,missedOxygen=fail,batterySeconds=seconds}
