-- Player profiles in a DataStore, with session locking.
--
-- Each key holds { data = <profile>, lock = { owner = <session id>, at = <os.time> } }.
--   Load:  UpdateAsync claims the lock if the key is free or the previous lease expired.
--   Save:  UpdateAsync writes only if this server still owns the lock, and refreshes it.
--   Leave: the final save releases the lock in the same write.
-- Saves happen on leave, every AutosaveSeconds, on shutdown (BindToClose), and right after
-- anything worth keeping (match rewards, purchases) through SaveSoon.
--
-- Safety rules:
--   * A failed load never becomes "new player": the profile is then in-memory only
--     (persistent = false) and is never written, so defaults cannot overwrite real progress.
--   * If another live server holds the lock after the retries, the player is kicked with a
--     message instead of being loaded twice.
--   * Losing the lock mid-session stops all further writes from this server.
--
-- In Studio, DataStores need a published test place with "Enable Studio Access to API
-- Services" on. Without it every profile simply runs unsaved, which is fine for gameplay tests.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local Progression = require(Shared.Util.Progression)

local DATA = ProgressionConfig.Data
-- game.JobId is "" in Studio, so use a GUID to identify this server session.
local SESSION_ID = HttpService:GenerateGUID(false)

local DataService = {}

export type Profile = {
	userId: number,
	key: string,
	data: { [string]: any },
	persistent: boolean, -- false = in-memory only, never written
	saving: boolean,
	saveQueued: boolean,
}

local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local loadedCallbacks: { (Player, Profile) -> () } = {}
local releasingCallbacks: { (Player, Profile) -> () } = {}
local warnedUnavailable = false

local function newData(): { [string]: any }
	return Progression.deepCopy(ProgressionConfig.DefaultProfile) :: any
end

local function warnUnavailable(reason: any)
	if not warnedUnavailable then
		warnedUnavailable = true
		warn(`[DataService] DataStore unavailable; profiles will not be saved this session. ({reason})`)
	end
end

-- Returns "ok" (with stored data, nil for a new player), "locked" or "error".
local function claim(key: string, userId: number): (string, any)
	if not store then
		return "error", nil
	end
	local claimed, lockedOut, loaded = false, false, nil
	local ok, err = pcall(function()
		(store :: DataStore):UpdateAsync(key, function(record)
			-- Must not yield, and may run more than once: reset the flags each time.
			claimed, lockedOut, loaded = false, false, nil
			if type(record) ~= "table" then
				record = {}
			end
			local lock = record.lock
			local now = os.time()
			if type(lock) == "table" and lock.owner ~= SESSION_ID and now - (lock.at or 0) < DATA.LeaseSeconds then
				lockedOut = true
				return nil -- another live server owns it: cancel the write
			end
			record.lock = { owner = SESSION_ID, at = now }
			claimed, loaded = true, record.data
			return record, { userId }
		end)
	end)
	if not ok then
		warnUnavailable(err)
		return "error", nil
	end
	if lockedOut then
		return "locked", nil
	end
	return if claimed then "ok" else "error", loaded
end

-- Writes the profile if this server still owns it. release = true also frees the lock.
local function write(profile: Profile, release: boolean): boolean
	if not store or not profile.persistent then
		return false
	end
	-- Snapshot first: the callback cannot yield and the live table keeps changing.
	local snapshot = Progression.deepCopy(profile.data)
	local lost = false
	local ok, err = pcall(function()
		(store :: DataStore):UpdateAsync(profile.key, function(record)
			lost = false
			if type(record) ~= "table" or type(record.lock) ~= "table" or record.lock.owner ~= SESSION_ID then
				lost = true
				return nil -- never write a stale snapshot over another server's data
			end
			record.data = snapshot
			record.lock = if release then nil else { owner = SESSION_ID, at = os.time() }
			return record, { profile.userId }
		end)
	end)
	if not ok then
		warn(`[DataService] Save failed for {profile.userId}: {err}`)
		return false
	end
	if lost then
		profile.persistent = false
		warn(`[DataService] Lost ownership of {profile.key}; this server will stop saving it.`)
		return false
	end
	return true
end

-- One save at a time per profile; a request during a save runs once more afterwards.
local function save(profile: Profile, release: boolean)
	if profile.saving then
		profile.saveQueued = true
		if release then
			-- Wait for the running save, then do the releasing one.
			while profile.saving do
				task.wait()
			end
			profile.saveQueued = false
			write(profile, true)
		end
		return
	end
	profile.saving = true
	write(profile, release)
	while profile.saveQueued and not release do
		profile.saveQueued = false
		write(profile, false)
	end
	profile.saving = false
end

local function onPlayerAdded(player: Player)
	local key = DATA.KeyPrefix .. player.UserId
	player:SetAttribute("DataStatus", "Loading")

	local status, stored = "error", nil
	for attempt = 1, DATA.ClaimAttempts do
		status, stored = claim(key, player.UserId)
		if status ~= "locked" or player.Parent == nil then
			break
		end
		if attempt < DATA.ClaimAttempts then
			task.wait(DATA.ClaimRetrySeconds)
		end
	end

	if status == "locked" then
		if player.Parent ~= nil then
			player:Kick("Your EGO STRIKERS data is still open on another server. Please rejoin in a minute.")
		end
		return
	end

	local profile: Profile = {
		userId = player.UserId,
		key = key,
		data = Progression.reconcile(if type(stored) == "table" then stored else newData(), ProgressionConfig.DefaultProfile :: any),
		persistent = status == "ok",
		saving = false,
		saveQueued = false,
	}

	if player.Parent == nil then
		-- Left while loading: release the lock we just took, change nothing.
		write(profile, true)
		return
	end

	profiles[player] = profile
	player:SetAttribute("DataStatus", if profile.persistent then "Saved" else "NotSaving")
	for _, callback in loadedCallbacks do
		task.spawn(callback, player, profile)
	end
end

local function onPlayerRemoving(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	for _, callback in releasingCallbacks do
		callback(player, profile) -- synchronous: last chance to write into profile.data
	end
	profiles[player] = nil
	save(profile, true)
end

function DataService.Init(_services) end

function DataService.Start()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(DATA.StoreName)
	end)
	if ok then
		store = result
	else
		warnUnavailable(result)
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	-- Autosave also refreshes each lease, so it runs even when nothing changed.
	task.spawn(function()
		while true do
			task.wait(DATA.AutosaveSeconds)
			for _, profile in profiles do
				if profile.persistent then
					task.spawn(save, profile, false)
				end
			end
		end
	end)

	-- Shutdown: save and release everyone still here (the server waits up to 30 s in total).
	game:BindToClose(function()
		local remaining = 0
		for player, profile in profiles do
			remaining += 1
			profiles[player] = nil
			task.spawn(function()
				for _, callback in releasingCallbacks do
					callback(player, profile)
				end
				save(profile, true)
				remaining -= 1
			end)
		end
		while remaining > 0 do
			task.wait()
		end
	end)
end

-- The profile once loaded, or nil while loading / after leaving.
function DataService.GetProfile(player: Player): Profile?
	return profiles[player]
end

-- Called (in a new thread) when a player's profile is ready, saved or not.
function DataService.OnLoaded(callback: (Player, Profile) -> ())
	table.insert(loadedCallbacks, callback)
	for player, profile in profiles do
		task.spawn(callback, player, profile)
	end
end

-- Called synchronously just before the final save; must not yield.
function DataService.OnReleasing(callback: (Player, Profile) -> ())
	table.insert(releasingCallbacks, callback)
end

-- Save in the background now (after rewards or a purchase) instead of waiting for autosave.
function DataService.SaveSoon(player: Player)
	local profile = profiles[player]
	if profile and profile.persistent then
		task.spawn(save, profile, false)
	end
end

return DataService
