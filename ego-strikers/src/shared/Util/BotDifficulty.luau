-- Bot difficulty levels. A level is a set of overrides on top of BalanceConfig.Bots and
-- BalanceConfig.GoalkeeperBot; this module merges them. Pure, so it can be unit tested.

local BotDifficulty = {}

export type Level = { Bots: { [string]: any }?, Keeper: { [string]: any }? }
export type Settings = { Level: string, Order: { string }, Levels: { [string]: Level } }

-- Is `name` one of the configured levels?
function BotDifficulty.isLevel(settings: Settings, name: any): boolean
	return type(name) == "string" and settings.Levels[name] ~= nil
end

local function merged(base: { [string]: any }, overrides: { [string]: any }?): { [string]: any }
	local result = table.clone(base)
	for key, value in overrides or {} do
		result[key] = value
	end
	return table.freeze(result)
end

-- The outfield and goalkeeper tuning for a level. An unknown name gives the configured
-- default level, and if that is missing too, the base numbers unchanged.
-- Returns: bots tuning, keeper tuning, the level name actually used.
function BotDifficulty.resolve(
	settings: Settings,
	name: any,
	baseBots: { [string]: any },
	baseKeeper: { [string]: any }
): ({ [string]: any }, { [string]: any }, string)
	local used = if BotDifficulty.isLevel(settings, name) then name else settings.Level
	local level = settings.Levels[used] or {}
	return merged(baseBots, level.Bots), merged(baseKeeper, level.Keeper), used
end

-- Which level the players want. `votes` is one level name per voting player.
--   * the level with the most votes wins
--   * on a tie, the current level stays if it is one of the tied levels; otherwise the
--     easiest of them wins (so nobody is pushed onto a harder level by a split vote)
--   * with no valid votes, the current level stays
function BotDifficulty.tally(settings: Settings, votes: { any }, current: string): string
	local counts: { [string]: number } = {}
	local best = 0
	for _, vote in votes do
		if BotDifficulty.isLevel(settings, vote) then
			counts[vote] = (counts[vote] or 0) + 1
			best = math.max(best, counts[vote])
		end
	end
	if best == 0 or counts[current] == best then
		return current
	end
	for _, name in settings.Order do
		if counts[name] == best then
			return name
		end
	end
	return current
end

return BotDifficulty
