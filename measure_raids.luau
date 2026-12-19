-- Studio, режим Edit. Местные закаты и сутки флага, питание турели в отдельной сети.
local shared=game.ReplicatedStorage.Shared
local day=require(shared.DayCycle)
local planet=require(shared.PlanetSpec)
local clock=require(shared.RaidClock)
local power=require(shared.PowerSpec)
local gridSource=game.ServerScriptService.Server.PowerGrid:Clone()
local grid=require(gridSource)
gridSource:Destroy()
local tested=0
local function verify(x,y,z,t)
	local f={placedAt=t,x=planet.centerX+x*planet.radius,y=planet.centerY+y*planet.radius,z=planet.centerZ+z*planet.radius}
	local s=clock.schedule(f)
	local first=s.start
	assert(first+s.duration>t and first<t+day.LENGTH)
	assert(day.elevation(x,y,z,first-.2)>0 and day.elevation(x,y,z,first+.2)<0)
	local days,active,waitTime,number=clock.read(s,t)
	assert(days==0 and number==1 and active==(day.elevation(x,y,z,t)<0))
	assert(math.abs(waitTime-(first-t+(if active then s.duration else 0)))<.001)
	for n=1,5 do
		local start=first+(n-1)*day.LENGTH
		local at=math.max(t,start+1)
		local lived,dark,remaining,night=clock.read(s,at)
		assert(lived==math.floor((at-t)/day.LENGTH) and dark and night==n)
		assert(math.abs(remaining-(start+s.duration-at))<.001 and day.elevation(x,y,z,at)<0)
		local _,after,untilNext,nextNight=clock.read(s,start+s.duration+.1)
		assert(not after and nextNight==n+1 and math.abs(untilNext-day.LENGTH+s.duration+.1)<.001)
	end
	tested+=1
end
for _,t in {0,225,884,884.9,885.1,889,1125,1364.9,1365.1,1577,3050} do
	verify(planet.spawnX,planet.spawnY,planet.spawnZ,t)
	verify(1,0,0,t)
	verify(0,0,-1,t)
	verify(0,0,1,t)
end
local up=Vector3.new(planet.spawnX,planet.spawnY,planet.spawnZ).Unit
local rotation=CFrame.fromMatrix(Vector3.zero,up:Cross(Vector3.zAxis).Unit,up)
local parts,wires={},{}
for id,kind in {"Battery","Solar","Turret","Generator"} do
	parts[id]={id=id,kind=kind,x=0,y=0,z=0,rotation=rotation}
	if id>1 then wires[id]={id=id,a=1,b=id,owner=1} end
end
local empty=grid.step(parts,wires,1,1125)
assert(not empty[3].on and empty[3].dark)
local noon=grid.step(parts,wires,250,225)
assert(not noon[3].on and noon[1].charge>0)
local night=grid.step(parts,wires,1,1125)
assert(night[3].on and math.abs(night[1].net+power.TURRET_DRAW)<.001)
wires[3]=nil
local off=grid.step(parts,wires,1,1125)
assert(not off[3].on and not off[3].linked and off[1].charge==night[1].charge)
wires[3]={id=3,a=1,b=3,owner=1}
parts[4].ice=100
local reserve
for i=1,1500 do
	local s=grid.step(parts,wires,1,1125)
	if s[1].reserve then reserve=s break end
end
assert(reserve and reserve[4].on and not reserve[3].on)
return {locationsAndTimes=tested,nightDraw=-night[1].net,oxygenProtected=reserve[4].on}
