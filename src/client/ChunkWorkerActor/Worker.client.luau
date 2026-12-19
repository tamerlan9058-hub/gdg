-- Параллельный воркер построения кусков планеты (запускается внутри каждого клона ChunkWorkerActor).
local Players = game:GetService("Players")

local actor = script:GetActor()
if not actor then
	return
end

local clientFolder = Players.LocalPlayer:WaitForChild("PlayerScripts"):WaitForChild("Client")
local ChunkWorker = require(clientFolder:WaitForChild("ChunkWorker"))
local resultEvent = actor:WaitForChild("Result") :: BindableEvent

actor:BindToMessageParallel(
	"build",
	function(
		jobId: number,
		face: number,
		u0: number,
		v0: number,
		size: number,
		span: number,
		ox: number,
		oy: number,
		oz: number,
		minW: number,
		meshScale: number,
		radius: number,
		cx: number,
		cy: number,
		cz: number,
		budget: number
	)
		local buf, actualMeshScale =
			ChunkWorker.compute(face, u0, v0, size, span, ox, oy, oz, minW, meshScale, radius, cx, cy, cz, budget, true)
		task.synchronize()
		resultEvent:Fire(jobId, buf, actualMeshScale)
	end
)

actor:SetAttribute("Ready", true)
