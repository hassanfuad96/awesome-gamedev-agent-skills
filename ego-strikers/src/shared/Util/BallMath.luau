--!strict
-- Pure ball maths, shared by the server (authoritative) and the client (visual prediction).
-- No Instances, no side effects, so it can be unit-tested outside Studio.

local BallMath = {}

function BallMath.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function BallMath.isFiniteNumber(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

function BallMath.isFiniteVector(v: Vector3): boolean
	return BallMath.isFiniteNumber(v.X) and BallMath.isFiniteNumber(v.Y) and BallMath.isFiniteNumber(v.Z)
end

function BallMath.flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function BallMath.flatUnit(v: Vector3): Vector3?
	local f = BallMath.flat(v)
	if f.Magnitude < 1e-4 then
		return nil
	end
	return f.Unit
end

-- Height of the floor under a Humanoid character.
function BallMath.groundY(rootCFrame: CFrame, rootSize: Vector3, hipHeight: number): number
	return rootCFrame.Position.Y - rootSize.Y / 2 - hipHeight
end

export type DribbleTuning = {
	DribbleDistance: number,
	DribbleSpeedLead: number,
}

-- Where the ball sits in front of a dribbling player.
function BallMath.dribblePoint(
	rootCFrame: CFrame,
	rootSize: Vector3,
	hipHeight: number,
	rootVelocity: Vector3,
	radius: number,
	tuning: DribbleTuning
): Vector3
	local look = BallMath.flatUnit(rootCFrame.LookVector) or Vector3.new(0, 0, -1)
	local speed = BallMath.flat(rootVelocity).Magnitude
	local distance = tuning.DribbleDistance + speed * tuning.DribbleSpeedLead
	local base = rootCFrame.Position
	local y = BallMath.groundY(rootCFrame, rootSize, hipHeight) + radius
	return Vector3.new(base.X, y, base.Z) + look * distance
end

export type HoldTuning = { HoldForward: number, HoldHeight: number }

-- Where a goalkeeper holds the ball in their hands.
function BallMath.handHoldPoint(rootCFrame: CFrame, rootSize: Vector3, hipHeight: number, tuning: HoldTuning): Vector3
	local look = BallMath.flatUnit(rootCFrame.LookVector) or Vector3.new(0, 0, -1)
	local base = rootCFrame.Position
	local y = BallMath.groundY(rootCFrame, rootSize, hipHeight) + tuning.HoldHeight
	return Vector3.new(base.X, y, base.Z) + look * tuning.HoldForward
end

export type PenaltyPitch = { Length: number, PenaltyDepth: number, PenaltyWidth: number }

-- True if a position is inside the penalty area of the team defending `side` (-1 or 1),
-- or in the goal behind it. Height is ignored.
function BallMath.insidePenaltyArea(position: Vector3, side: number, pitch: PenaltyPitch): boolean
	local fromGoalLine = pitch.Length / 2 - side * position.X
	return fromGoalLine <= pitch.PenaltyDepth and math.abs(position.Z) <= pitch.PenaltyWidth / 2
end

-- Angular velocity that makes a ball look like it rolls along the floor at `velocity`.
function BallMath.rollingAngularVelocity(velocity: Vector3, radius: number): Vector3
	return Vector3.yAxis:Cross(BallMath.flat(velocity)) / radius
end

export type ShotTuning = {
	MinSpeed: number,
	MaxSpeed: number,
	MinLoft: number,
	MaxLoft: number,
	NeutralAimPitch: number,
	MinAimPitch: number,
	MaxAimPitch: number,
	AimPitchLoftScale: number,
	SweetSpotEnd: number,
	BaseSpreadDeg: number,
	OverchargeSpreadDeg: number,
	OverchargeLoft: number,
}

-- aimFlat: horizontal unit aim. aimPitch: Y of the unit camera look vector.
-- charge: 0..1. roll: random number in [-1, 1] chosen by the server.
function BallMath.shotVelocity(
	aimFlat: Vector3,
	aimPitch: number,
	charge: number,
	roll: number,
	t: ShotTuning
): Vector3
	charge = math.clamp(charge, 0, 1)
	roll = math.clamp(roll, -1, 1)

	local speed = BallMath.lerp(t.MinSpeed, t.MaxSpeed, charge)

	local over = 0
	if charge > t.SweetSpotEnd then
		over = (charge - t.SweetSpotEnd) / (1 - t.SweetSpotEnd)
	end

	local spread = math.rad(t.BaseSpreadDeg + over * t.OverchargeSpreadDeg) * roll
	local direction = CFrame.Angles(0, spread, 0):VectorToWorldSpace(aimFlat)

	local pitch = math.clamp(aimPitch - t.NeutralAimPitch, t.MinAimPitch, t.MaxAimPitch)
	local loft = BallMath.lerp(t.MinLoft, t.MaxLoft, charge * charge)
		+ pitch * t.AimPitchLoftScale
		+ over * t.OverchargeLoft * math.abs(roll)

	return direction * speed + Vector3.new(0, math.max(loft, 0), 0)
end

export type PassTuning = {
	MinSpeed: number,
	MaxSpeed: number,
	SpeedPerStud: number,
	Loft: number,
	ConeDegrees: number,
	MaxRange: number,
	NoTargetSpeed: number,
}

export type PassCandidate = {
	position: Vector3,
	velocity: Vector3,
	player: any,
}

-- Picks the teammate best matching the aim: inside the cone, closer to the aim line,
-- nearer preferred. Returns nil when nobody fits.
function BallMath.choosePassTarget(
	origin: Vector3,
	aimFlat: Vector3,
	candidates: { PassCandidate },
	t: PassTuning
): PassCandidate?
	local minDot = math.cos(math.rad(t.ConeDegrees))
	local best: PassCandidate? = nil
	local bestScore = -math.huge
	for _, candidate in candidates do
		local offset = BallMath.flat(candidate.position - origin)
		local distance = offset.Magnitude
		if distance > 1 and distance <= t.MaxRange then
			local dot = aimFlat:Dot(offset / distance)
			if dot >= minDot then
				local score = dot * 2 - distance / t.MaxRange
				if score > bestScore then
					bestScore = score
					best = candidate
				end
			end
		end
	end
	return best
end

-- Ground pass to a moving teammate, led by their current velocity.
function BallMath.passVelocity(origin: Vector3, targetPosition: Vector3, targetVelocity: Vector3, t: PassTuning): Vector3
	local aimPoint = targetPosition
	local speed = t.MinSpeed
	for _ = 1, 2 do
		local distance = BallMath.flat(aimPoint - origin).Magnitude
		speed = math.clamp(t.MinSpeed + distance * t.SpeedPerStud, t.MinSpeed, t.MaxSpeed)
		aimPoint = targetPosition + BallMath.flat(targetVelocity) * (distance / speed)
	end
	local direction = BallMath.flatUnit(aimPoint - origin) or Vector3.new(0, 0, -1)
	return direction * speed + Vector3.new(0, t.Loft, 0)
end

export type PowerShotTuning = {
	Speed: number,
	SpreadDeg: number,
	MinLoft: number,
	LoftScale: number,
}

-- Power Shot: fixed high speed along the aim; camera pitch sets the height.
function BallMath.powerShotVelocity(
	aimFlat: Vector3,
	aimPitch: number,
	neutralPitch: number,
	roll: number,
	t: PowerShotTuning
): Vector3
	local spread = math.rad(t.SpreadDeg) * math.clamp(roll, -1, 1)
	local direction = CFrame.Angles(0, spread, 0):VectorToWorldSpace(aimFlat)
	local loft = math.max(t.MinLoft, t.MinLoft + (aimPitch - neutralPitch) * t.LoftScale)
	return direction * t.Speed + Vector3.new(0, loft, 0)
end

export type CurveTuning = {
	Speed: number,
	LaunchAngleDeg: number,
	MinBendDistance: number,
	MaxBendDistance: number,
	Loft: number,
}

-- Curve Shot. The ball leaves at LaunchAngleDeg off the aim, on the outside, then a sideways
-- acceleration bends it back so it rejoins the aim line at the distance of the goal.
-- Bends towards the middle of the pitch (Z = 0), like a winger's shot to the far post.
-- Returns the launch velocity, the bend side (+1 / -1, see curveAcceleration) and the
-- sideways acceleration in studs/s^2.
function BallMath.curveShot(
	origin: Vector3,
	aimFlat: Vector3,
	goalCenter: Vector3,
	t: CurveTuning
): (Vector3, number, number)
	local lateral = Vector3.yAxis:Cross(aimFlat) -- perpendicular to the aim, horizontal
	local side = 1
	if math.abs(origin.Z) > 4 and lateral.Z * origin.Z > 0 then
		side = -1 -- flip so the bend points towards Z = 0
	end
	local bend = lateral * side
	local tanAngle = math.tan(math.rad(t.LaunchAngleDeg))
	local launch = (aimFlat - bend * tanAngle).Unit

	local distance = math.clamp(BallMath.flat(goalCenter - origin).Magnitude, t.MinBendDistance, t.MaxBendDistance)
	-- Lateral offset at `distance` is distance * tan; cover it in time distance / speed.
	local acceleration = 2 * t.Speed * t.Speed * tanAngle / distance

	return launch * t.Speed + Vector3.new(0, t.Loft, 0), side, acceleration
end

-- Sideways acceleration for a curving ball, perpendicular to its current horizontal travel.
function BallMath.curveAcceleration(velocity: Vector3, side: number, acceleration: number): Vector3
	local flatDirection = BallMath.flatUnit(velocity)
	if not flatDirection then
		return Vector3.zero
	end
	return Vector3.yAxis:Cross(flatDirection) * side * acceleration
end

-- Formation slot position. side: -1 or 1 (the half the team defends).
function BallMath.formationPosition(side: number, depth: number, lateral: number, floorY: number): Vector3
	-- Attacking towards -side: left is -Z for the team defending -X, +Z for the other.
	return Vector3.new(side * depth, floorY, lateral * -side)
end

return BallMath
