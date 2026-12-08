-- Decisions for AI outfield players. Pure maths, no Instances, so it can be unit tested.
-- BotService moves the bots and BallService applies the rules.
--
-- `side` is the end a team defends: -1 or 1 along X. A team attacks towards -side.

local BotBrain = {}

export type Pitch = { Length: number, Width: number, GoalWidth: number }
export type ShapeTuning = {
	FollowX: number,
	FollowZ: number,
	AttackPush: number,
	DefendDrop: number,
	EdgeMargin: number,
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Where a bot should stand when it is not going for the ball. `home` is its formation
-- spot; the whole team slides with the ball, steps up when it has the ball ("Attack") and
-- drops off when the other team has it ("Defend"). Anything else is neutral.
function BotBrain.shapePosition(
	home: Vector3,
	side: number,
	ballPosition: Vector3,
	state: string,
	pitch: Pitch,
	tuning: ShapeTuning
): Vector3
	local push = 0
	if state == "Attack" then
		push = tuning.AttackPush * pitch.Length
	elseif state == "Defend" then
		push = -tuning.DefendDrop * pitch.Length
	end
	local x = home.X + ballPosition.X * tuning.FollowX - side * push
	local z = home.Z + (ballPosition.Z - home.Z) * tuning.FollowZ
	local maxX = pitch.Length / 2 - tuning.EdgeMargin
	local maxZ = pitch.Width / 2 - tuning.EdgeMargin
	return Vector3.new(math.clamp(x, -maxX, maxX), 0, math.clamp(z, -maxZ, maxZ))
end

-- True when a shot from here is worth taking: close enough, and not from a hopeless angle
-- out by the corner flag.
function BotBrain.canShoot(position: Vector3, side: number, pitch: Pitch, shootRange: number): boolean
	local goal = Vector3.new(-side * pitch.Length / 2, 0, 0)
	local offset = flat(goal - position)
	local distance = offset.Magnitude
	if distance > shootRange then
		return false
	end
	local depth = math.abs(offset.X) -- distance from the goal line
	return math.abs(position.Z) <= pitch.GoalWidth / 2 + depth * 0.9
end

-- Which way to run with the ball: at the goal, bending away from the nearest opponent if
-- they are in the way. Returns a flat unit vector.
function BotBrain.dribbleDirection(position: Vector3, side: number, pitch: Pitch, nearestOpponent: Vector3?): Vector3
	local goal = Vector3.new(-side * pitch.Length / 2, 0, 0)
	local toGoal = flat(goal - position)
	local direction = if toGoal.Magnitude > 0.5 then toGoal.Unit else Vector3.new(-side, 0, 0)
	if nearestOpponent then
		local toOpponent = flat(nearestOpponent - position)
		local distance = toOpponent.Magnitude
		if distance > 0.5 and distance < 12 and toOpponent.Unit:Dot(direction) > 0.3 then
			-- Step to the side the opponent is not on.
			local right = Vector3.new(-direction.Z, 0, direction.X)
			local sideways = if toOpponent:Dot(right) > 0 then -right else right
			direction = (direction + sideways * 0.9).Unit
		end
	end
	return direction
end

-- The `count` candidates nearest to `point`, as a set of their indices.
function BotBrain.nearestIndices(point: Vector3, positions: { Vector3 }, count: number): { [number]: boolean }
	local order = {}
	for index, position in positions do
		table.insert(order, { index = index, distance = flat(position - point).Magnitude })
	end
	table.sort(order, function(a, b)
		return a.distance < b.distance
	end)
	local chosen = {}
	for i = 1, math.min(count, #order) do
		chosen[order[i].index] = true
	end
	return chosen
end

return BotBrain
