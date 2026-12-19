-- Studio Playtest, Client only. Replace MODE with idle, flight or shift.
-- Start with a Scriptable camera after the terrain has settled. For shift, first
-- anchor the test character at radius 4095 with positive X and Z = 0.
-- Stop Playtest after the measurement to restore the normal avatar and camera.
local player=game.Players.LocalPlayer
local rs=game:GetService("RunService")
local main=player.PlayerScripts.Client.Main
local c=workspace.CurrentCamera
local root=player.Character.HumanoidRootPart
local frames,ms,count,shift = {},{},{},{}
local stats=game:GetService("Stats")
local tris,calls=0,0
local i=0
local mode="MODE"
local before,after,camBefore,camAfter
local first=c.CFrame
local stepId="CosmosMeasure"
local shiftAt
local done=false
rs:BindToRenderStep(stepId,Enum.RenderPriority.Camera.Value-1,function(dt)
	if mode=="flight" then
		local v=Vector3.new(1.5*i,0,0)
		c.CFrame=first+v
		c.Focus=CFrame.new(c.CFrame.Position+c.CFrame.LookVector*400)
	elseif mode=="shift" and i==20 then
		local offset=Vector3.new(math.sqrt(4096^2-root.Position.Y^2)+0.1-root.Position.X,0,0)
		root.CFrame+=offset
		c.CFrame+=offset
		c.Focus+=offset
		before=root.Position
		camBefore=c.CFrame.Position-before
	end
end)
rs:BindToRenderStep(stepId.."Result",Enum.RenderPriority.Last.Value+1,function(dt)
	i+=1
	frames[i]=dt*1000
	tris+=stats.SceneTriangleCount
	calls+=stats.SceneDrawcallCount
	ms[i]=main:GetAttribute("UpdateMs") or -1
	count[i]=main:GetAttribute("VisibleChunks")
	shift[i]=main:GetAttribute("OriginShifts")
	if i>1 and shift[i]~=shift[i-1] then
		shiftAt=i
		after=root.Position
		camAfter=c.CFrame.Position-after
	end
	if i==60 then
		rs:UnbindFromRenderStep(stepId)
		rs:UnbindFromRenderStep(stepId.."Result")
		done=true
	end
end)
repeat task.wait() until done
local data={triangles=math.floor(tris/60),drawCalls=math.floor(calls/60),dt=frames,update=ms,shown=count,shifts=shift,mode=mode,shiftAt=shiftAt}
if before then
	data.originMs=main:GetAttribute("OriginMs")
	data.groundMs=main:GetAttribute("GroundMs")
	data.shiftFrame=frames[shiftAt]
	data.shiftUpdate=ms[shiftAt]
	data.nextFrame=frames[shiftAt+1]
	data.before=tostring(before)
	data.beforeRadius=before.Magnitude
	data.after=tostring(after)
	if after then
		data.afterRadius=after.Magnitude
		data.cameraDrift=math.abs(camBefore.Magnitude-camAfter.Magnitude)
	end
end
return game:GetService("HttpService"):JSONEncode(data)
