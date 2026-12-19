-- Последний проверенный доклад CharacterSync. Серверный HumanoidRootPart стоит в рамке
-- владельца, поэтому ни расстояние до флага, ни расход кислорода по нему не узнать.

export type Pose = {
	character: Model,
	time: number,
	receivedAt: number,
	x: number, y: number, z: number,
	piloting: boolean,
	inStation: boolean,
}

local PositionStore = {}
local poses: { [Player]: Pose } = {}

function PositionStore.get(player: Player): Pose?
	local pose = poses[player]
	return if pose and pose.character == player.Character then pose else nil
end

function PositionStore.report(player: Player, character: Model, t: number, x: number, y: number, z: number, piloting: boolean, inStation: boolean): Pose?
	local pose = PositionStore.get(player)
	-- Ненадёжные пакеты приходят и не по порядку.
	if pose and t <= pose.time then
		return nil
	end
	local latest = {
		character = character, time = t, receivedAt = os.clock(),
		x = x, y = y, z = z, piloting = piloting, inStation = inStation,
	}
	poses[player] = latest
	return latest
end

function PositionStore.remove(player: Player)
	poses[player] = nil
end

return PositionStore
