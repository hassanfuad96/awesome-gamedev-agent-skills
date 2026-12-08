-- Decisions for AI goalkeepers. Pure maths, no Instances, so it can be unit tested.
-- KeeperBotService moves the bots; BallService decides what they catch.
--
-- Positions are world space. `side` is the end the keeper defends: -1 or 1 along X.

local KeeperBrain = {}

export type Pitch = { Length: number, GoalWidth: number }
export type Tuning = {
	RestOut: number,
	CloseRange: number,
	CloseOutFraction: number,
	MinOut: number,
	MaxOut: number,
	LineMargin: number,
	ThreatSpeed: number,
	ThreatSeconds: number,
	ThreatMargin: number,
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function KeeperBrain.goalCentre(side: number, pitch: Pitch): Vector3
	return Vector3.new(side * pitch.Length / 2, 0, 0)
end

-- Where to stand when nothing is happening: on the line from the middle of the goal to the
-- ball, a few studs out. The keeper comes further out as the ball gets close (narrowing the
-- angle), and never leaves the space between the posts.
function KeeperBrain.homePosition(ballPosition: Vector3, side: number, pitch: Pitch, tuning: Tuning): Vector3
	local goal = KeeperBrain.goalCentre(side, pitch)
	local toBall = flat(ballPosition - goal)
	local distance = toBall.Magnitude
	local out = tuning.RestOut
	if distance <= tuning.CloseRange then
		out = math.clamp(distance * tuning.CloseOutFraction, tuning.MinOut, tuning.MaxOut)
	end
	local direction = if distance > 0.5 then toBall / distance else Vector3.new(-side, 0, 0)
	local point = goal + direction * out

	local maxDepth = pitch.Length / 2 - tuning.LineMargin -- never behind the goal line
	local depth = math.min(side * point.X, maxDepth)
	local halfMouth = pitch.GoalWidth / 2 - 1
	return Vector3.new(side * depth, 0, math.clamp(point.Z, -halfMouth, halfMouth))
end

-- If the ball is flying at the goal, where it will cross the keeper's depth and how soon.
-- Returns nil when it is too slow, too far away, or going wide. Drag is ignored, so slow
-- rolling balls are judged a little early; that is fine for a keeper.
function KeeperBrain.shotIntercept(
	ballPosition: Vector3,
	ballVelocity: Vector3,
	keeperX: number,
	side: number,
	pitch: Pitch,
	tuning: Tuning
): (number?, number?)
	local towardsGoal = ballVelocity.X * side
	if towardsGoal < tuning.ThreatSpeed then
		return nil, nil
	end
	local travel = (keeperX - ballPosition.X) * side
	if travel <= 0 then
		-- Already past the keeper: judge it at the goal line instead.
		travel = pitch.Length / 2 - side * ballPosition.X
		if travel <= 0 then
			return nil, nil
		end
	end
	local seconds = travel / towardsGoal
	if seconds > tuning.ThreatSeconds then
		return nil, nil
	end
	local z = ballPosition.Z + ballVelocity.Z * seconds
	if math.abs(z) > pitch.GoalWidth / 2 + tuning.ThreatMargin then
		return nil, nil
	end
	return z, seconds
end

export type Candidate = { position: Vector3, velocity: Vector3, bonus: number? }

-- Who to throw to: the teammate in range with the most space, with a small preference for
-- players further up the pitch. Returns nil if everyone is marked or out of range.
function KeeperBrain.chooseThrowTarget(
	origin: Vector3,
	side: number,
	teammates: { Candidate },
	opponents: { Vector3 },
	maxRange: number,
	minSpace: number
): Candidate?
	local best: Candidate? = nil
	local bestScore = -math.huge
	for _, mate in teammates do
		local distance = flat(mate.position - origin).Magnitude
		if distance > maxRange or distance < 8 then
			continue
		end
		local space = math.huge
		for _, opponent in opponents do
			space = math.min(space, flat(opponent - mate.position).Magnitude)
		end
		if space < minSpace then
			continue
		end
		local upfield = -side * (mate.position.X - origin.X)
		local score = math.min(space, 40) + upfield * 0.3 + (mate.bonus or 0)
		if score > bestScore then
			best = mate
			bestScore = score
		end
	end
	return best
end

return KeeperBrain
