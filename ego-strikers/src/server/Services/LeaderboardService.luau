-- Global leaderboards on OrderedDataStores (level, goals, wins).
-- Scores are written when a saved profile earns match rewards; the top entries are read every
-- RefreshSeconds and replicated as JSON attributes on ReplicatedStorage.Leaderboards:
--   [boardId] = '[{"rank":1,"name":"...","value":12}, ...]'
-- Every call is wrapped in pcall; a failure just keeps the previous board.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local Progression = require(Shared.Util.Progression)

local CONFIG = ProgressionConfig.Leaderboards
local Folder = ReplicatedStorage:WaitForChild("Leaderboards")

local LeaderboardService = {}

local stores: { [string]: OrderedDataStore } = {}
local nameCache: { [number]: string } = {}

local function nameFor(userId: number): string
	local cached = nameCache[userId]
	if cached then
		return cached
	end
	local player = Players:GetPlayerByUserId(userId)
	local name = if player then player.Name else nil
	if not name then
		local ok, result = pcall(function()
			return Players:GetNameFromUserIdAsync(userId)
		end)
		name = if ok then result else `Player {userId}`
	end
	nameCache[userId] = name :: string
	return name :: string
end

local function statValue(data: { [string]: any }, stat: string): number
	if stat == "totalXp" then
		return math.floor(data.totalXp or 0)
	end
	return math.floor((data.stats and data.stats[stat]) or 0)
end

local function refreshBoard(board)
	local store = stores[board.Id]
	if not store then
		return
	end
	local ok, pages = pcall(function()
		return store:GetSortedAsync(false, CONFIG.Size)
	end)
	if not ok then
		return
	end
	local entries = {}
	for rank, entry in pages:GetCurrentPage() do
		local userId = tonumber(entry.key)
		if userId then
			local value = entry.value
			if board.Stat == "totalXp" then
				-- Ranked by total XP, shown as a level.
				value = Progression.levelFromTotalXp(value, ProgressionConfig.Levels)
			end
			table.insert(entries, { rank = rank, name = nameFor(userId), value = value })
		end
	end
	Folder:SetAttribute(board.Id, HttpService:JSONEncode(entries))
end

function LeaderboardService.Init(_services) end

function LeaderboardService.Start()
	for _, board in CONFIG.Boards do
		local ok, store = pcall(function()
			return DataStoreService:GetOrderedDataStore(board.Store)
		end)
		if ok then
			stores[board.Id] = store
		end
		Folder:SetAttribute(board.Id, "[]")
	end

	task.spawn(function()
		while true do
			for _, board in CONFIG.Boards do
				refreshBoard(board)
			end
			task.wait(CONFIG.RefreshSeconds)
		end
	end)
end

-- Write a player's current scores. Call only for saved (persistent) profiles, after a match.
function LeaderboardService.Submit(userId: number, data: { [string]: any })
	for _, board in CONFIG.Boards do
		local store = stores[board.Id]
		local value = statValue(data, board.Stat)
		if store and value > 0 then
			task.spawn(function()
				pcall(function()
					store:SetAsync(tostring(userId), value)
				end)
			end)
		end
	end
end

return LeaderboardService
