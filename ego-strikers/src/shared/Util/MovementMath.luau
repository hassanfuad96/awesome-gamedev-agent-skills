--!strict
-- Pure movement-check maths for MovementGuardService. No Instances, so it is unit-tested.

local MovementMath = {}

function MovementMath.flatDistance(a: Vector3, b: Vector3): number
	local dx, dz = b.X - a.X, b.Z - a.Z
	return math.sqrt(dx * dx + dz * dz)
end

export type PitchBounds = {
	Length: number,
	Width: number,
	FloorY: number,
	GoalDepth: number,
}

-- True if a character position is within the arena (pitch, goals and margin) and not too high.
function MovementMath.insideBounds(position: Vector3, pitch: PitchBounds, margin: number, maxHeight: number): boolean
	if math.abs(position.X) > pitch.Length / 2 + pitch.GoalDepth + margin then
		return false
	end
	if math.abs(position.Z) > pitch.Width / 2 + margin then
		return false
	end
	local height = position.Y - pitch.FloorY
	return height <= maxHeight and height >= -margin
end

-- One sample of the movement budget.
--   budget: allowance carried over from earlier samples (studs)
--   burst:  one-off allowance from an accepted dash or lunge (studs)
--   moved:  horizontal distance since the last accepted position
-- The budget first fills by allowedSpeed * elapsed, capped at slack + allowedSpeed *
-- bufferSeconds. Movement is paid from the budget, then from the burst allowance.
-- Returns whether the movement is accepted, and the budget and burst left over. When it is
-- not accepted the returned budget is the filled one and nothing has been spent.
function MovementMath.spend(
	budget: number,
	burst: number,
	moved: number,
	allowedSpeed: number,
	elapsed: number,
	slack: number,
	bufferSeconds: number
): (boolean, number, number)
	local cap = slack + allowedSpeed * bufferSeconds
	local filled = math.min(budget + allowedSpeed * elapsed, cap)
	if moved <= filled then
		return true, filled - moved, burst
	end
	local shortfall = moved - filled
	if shortfall <= burst then
		return true, 0, burst - shortfall
	end
	return false, filled, burst
end

return MovementMath
