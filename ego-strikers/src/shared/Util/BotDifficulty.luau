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

return BotDifficulty
