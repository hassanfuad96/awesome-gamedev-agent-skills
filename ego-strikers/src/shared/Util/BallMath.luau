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

-- Formation slot position. side: -1 or 1 (the half the team defends).
function BallMath.formationPosition(side: number, depth: number, lateral: number, floorY: number): Vector3
	-- Attacking towards -side: left is -Z for the team defending -X, +Z for the other.
	return Vector3.new(side * depth, floorY, lateral * -side)
end

return BallMath
