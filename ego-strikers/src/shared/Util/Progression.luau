--!strict
-- Pure progression maths: levels, ratings, rewards and unlock checks. No Instances, so it can
-- be unit-tested outside Studio. Tuning tables come from ProgressionConfig.

local Progression = {}

export type LevelTuning = { MaxLevel: number, Base: number, Growth: number }

-- XP needed to go from `level` to `level + 1`.
function Progression.xpForLevel(level: number, t: LevelTuning): number
	return t.Base + (level - 1) * t.Growth
end

-- Returns level, XP into that level, XP needed for the next level (0 at max level).
function Progression.levelFromTotalXp(totalXp: number, t: LevelTuning): (number, number, number)
	local level = 1
	local remaining = math.max(0, math.floor(totalXp))
	while level < t.MaxLevel do
		local needed = Progression.xpForLevel(level, t)
		if remaining < needed then
			return level, remaining, needed
		end
		remaining -= needed
		level += 1
	end
	return t.MaxLevel, 0, 0
end

export type RatingTuning = {
	Base: number,
	PerEvent: { [string]: number },
	WinBonus: number,
	ReferenceMinutes: number,
	Min: number,
	Max: number,
}

-- Match rating out of 10, rounded to one decimal.
function Progression.rating(events: { [string]: number }, secondsPlayed: number, outcome: string, t: RatingTuning): number
	local contribution = 0
	for event, weight in t.PerEvent do
		contribution += (events[event] or 0) * weight
	end
	-- Scale to the reference length, but never boost a cameo by more than 2x.
	local minutes = math.max(secondsPlayed / 60, t.ReferenceMinutes / 2)
	contribution *= t.ReferenceMinutes / minutes
	local value = t.Base + contribution + (if outcome == "Win" then t.WinBonus else 0)
	value = math.clamp(value, t.Min, t.Max)
	return math.floor(value * 10 + 0.5) / 10
end

export type RewardTuning = {
	BaseXp: number,
	OutcomeXp: { [string]: number },
	XpPerEvent: { [string]: number },
	MaxXpPerMatch: number,
	BaseCoins: number,
	OutcomeCoins: { [string]: number },
	MvpCoins: number,
	XpPerBonusCoin: number,
	MaxBonusCoins: number,
}

-- XP and coins for one player's match. playedFraction (0..1) scales XP for late joiners.
function Progression.matchRewards(
	events: { [string]: number },
	outcome: string,
	isMvp: boolean,
	playedFraction: number,
	t: RewardTuning
): (number, number)
	local eventXp = 0
	for event, perEvent in t.XpPerEvent do
		eventXp += (events[event] or 0) * perEvent
	end
	local xp = t.BaseXp + (t.OutcomeXp[outcome] or 0) + eventXp
	xp = math.min(xp, t.MaxXpPerMatch)
	xp = math.floor(xp * math.clamp(playedFraction, 0.25, 1))

	local bonusCoins = math.min(math.floor(eventXp / t.XpPerBonusCoin), t.MaxBonusCoins)
	local coins = t.BaseCoins + (t.OutcomeCoins[outcome] or 0) + bonusCoins + (if isMvp then t.MvpCoins else 0)
	return xp, coins
end

export type UnlockRule = { Level: number, Coins: number }

-- An ability/ultimate is unlocked if it has no rule, the level is reached, or it was bought.
function Progression.isUnlocked(
	id: string,
	level: number,
	purchased: { [string]: boolean },
	unlocks: { [string]: UnlockRule }
): boolean
	local rule = unlocks[id]
	if not rule then
		return true
	end
	return level >= rule.Level or purchased[id] == true
end

-- Deep-copies `defaults` into missing keys of `data` (arrays are taken whole, not merged).
function Progression.reconcile(data: { [any]: any }, defaults: { [any]: any }): { [any]: any }
	for key, defaultValue in defaults do
		local current = data[key]
		if current == nil then
			data[key] = if type(defaultValue) == "table" then Progression.deepCopy(defaultValue) else defaultValue
		elseif type(defaultValue) == "table" and type(current) == "table" and #defaultValue == 0 then
			Progression.reconcile(current, defaultValue)
		end
	end
	return data
end

function Progression.deepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value :: any do
		copy[k] = Progression.deepCopy(v)
	end
	return copy :: any
end

return Progression
