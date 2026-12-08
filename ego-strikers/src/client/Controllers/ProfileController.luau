-- Profile menu (P, gamepad D-pad up, or the PROFILE button) with three tabs:
--   PROFILE   level, XP, coins and career stats
--   SHOP      unlock abilities early with coins, signature colour, shirt number
--   RANKINGS  global leaderboards
-- Also shows the post-match rewards panel when the server sends "Rewards".
--
-- Everything shown comes from replicated attributes; every button is a request on
-- ProfileRemote that the server validates. Built from code for the prototype, like the HUD.

local ContextActionService = game:GetService("ContextActionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))
local AbilityConfig = require(Shared.Config.AbilityConfig)
local GameConfig = require(Shared.Config.GameConfig)
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local Progression = require(Shared.Util.Progression)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local ProfileRemote = Remotes:WaitForChild("ProfileRemote")
local MatchRemote = Remotes:WaitForChild("MatchRemote")
local Leaderboards = ReplicatedStorage:WaitForChild("Leaderboards")

local localPlayer = Players.LocalPlayer

local PANEL = Color3.fromRGB(10, 12, 18)
local CARD = Color3.fromRGB(24, 28, 40)
local WHITE = Color3.fromRGB(240, 244, 255)
local MUTED = Color3.fromRGB(120, 130, 150)
local BLUE = Color3.fromRGB(0, 140, 255)
local GOLD = Color3.fromRGB(255, 200, 40)
local GOOD = Color3.fromRGB(120, 255, 120)
local ERROR = Color3.fromRGB(255, 90, 80)
local FONT = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamBold

local STAT_ROWS = {
	{ "Matches", "matches" },
	{ "Wins", "wins" },
	{ "Goals", "goals" },
	{ "Assists", "assists" },
	{ "Dribbles", "dribbles" },
	{ "Tackles", "tackles" },
	{ "Saves", "saves" },
	{ "Interceptions", "interceptions" },
	{ "Passes", "passes" },
	{ "Shots on target", "shotsOnTarget" },
	{ "MVP awards", "mvps" },
}
local EVENT_LABELS = {
	{ "Goal", "Goals" },
	{ "Assist", "Assists" },
	{ "Dribble", "Dribbles" },
	{ "Tackle", "Tackles" },
	{ "Save", "Saves" },
	{ "Interception", "Interceptions" },
	{ "Pass", "Passes" },
	{ "ShotOnTarget", "Shots on target" },
}

local ProfileController = {}

local sounds: any = nil -- SoundController, set in Start

local gui: ScreenGui
local rewardsGui: ScreenGui
local tabs: { [string]: Frame } = {}
local tabButtons: { [string]: TextButton } = {}
local refs: { [string]: any } = {}
local currentTab = "PROFILE"
local rewardsToken = 0

-- Helpers -----------------------------------------------------------------------------------

local function decode(attributeOwner: Instance, name: string): any
	local raw = attributeOwner:GetAttribute(name)
	if type(raw) ~= "string" then
		return {}
	end
	local ok, value = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok and type(value) == "table" then value else {}
end

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = color
	s.Thickness = thickness
	s.Parent = parent
	return s
end

local function text(parent: Instance, value: string, position: UDim2, size: UDim2, font: Enum.Font?, color: Color3?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Position = position
	l.Size = size
	l.Font = font or FONT_BODY
	l.Text = value
	l.TextColor3 = color or WHITE
	l.TextScaled = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Parent = parent
	return l
end

local function button(parent: Instance, value: string, position: UDim2, size: UDim2): TextButton
	local b = Instance.new("TextButton")
	b.Position = position
	b.Size = size
	b.BackgroundColor3 = CARD
	b.Font = FONT_BODY
	b.Text = value
	b.TextColor3 = WHITE
	b.TextScaled = true
	corner(b, 8)
	stroke(b, MUTED, 1)
	local p = Instance.new("UIPadding")
	p.PaddingTop = UDim.new(0.2, 0)
	p.PaddingBottom = UDim.new(0.2, 0)
	p.PaddingLeft = UDim.new(0, 6)
	p.PaddingRight = UDim.new(0, 6)
	p.Parent = b
	b.Parent = parent
	return b
end

local function level(): number
	return localPlayer:GetAttribute("Level") or 1
end

local function isUnlocked(id: string): boolean
	return Progression.isUnlocked(id, level(), decode(localPlayer, "Purchased"), ProgressionConfig.Unlocks)
end

local function nameOf(id: string): string
	local def = AbilityConfig.Abilities[id] or AbilityConfig.Ultimates[id]
	return if def then def.Name else id
end

-- Refresh -----------------------------------------------------------------------------------

local function refreshProfile()
	local needed = localPlayer:GetAttribute("LevelXPNeeded") or 0
	local into = localPlayer:GetAttribute("LevelXP") or 0
	refs.Level.Text = `LEVEL {level()}`
	refs.XpText.Text = if needed > 0 then `{into} / {needed} XP` else "MAX LEVEL"
	refs.XpFill.Size = UDim2.fromScale(if needed > 0 then math.clamp(into / needed, 0, 1) else 1, 1)
	refs.Coins.Text = `{localPlayer:GetAttribute("Coins") or 0} Ego Coins`

	local status = localPlayer:GetAttribute("DataStatus")
	if status == "Saved" then
		refs.DataStatus.Text = "Progress is saved automatically."
		refs.DataStatus.TextColor3 = MUTED
	elseif status == "NotSaving" then
		refs.DataStatus.Text = "Progress is NOT being saved this session (data store unavailable)."
		refs.DataStatus.TextColor3 = ERROR
	else
		refs.DataStatus.Text = "Loading your profile..."
		refs.DataStatus.TextColor3 = MUTED
	end

	local stats = decode(localPlayer, "Stats")
	for _, row in STAT_ROWS do
		refs[`Stat_{row[2]}`].Text = tostring(stats[row[2]] or 0)
	end
	local matches = stats.matches or 0
	refs.WinRate.Text = if matches > 0 then `{math.floor((stats.wins or 0) / matches * 100 + 0.5)}%` else "-"

	local favourite, mostUses = nil, 0
	if type(stats.abilityUses) == "table" then
		for id, uses in stats.abilityUses do
			if type(uses) == "number" and uses > mostUses then
				favourite, mostUses = id, uses
			end
		end
	end
	refs.Favourite.Text = if favourite then `{nameOf(favourite)} ({mostUses} uses)` else "-"
end

local function refreshShop()
	local coins = localPlayer:GetAttribute("Coins") or 0
	refs.ShopCoins.Text = `{coins} Ego Coins`

	for id, row in refs.UnlockRows do
		local rule = ProgressionConfig.Unlocks[id]
		if isUnlocked(id) then
			row.Button.Text = "UNLOCKED"
			row.Button.TextColor3 = GOOD
			row.Button.AutoButtonColor = false
		else
			row.Button.Text = `UNLOCK · {rule.Coins}`
			row.Button.TextColor3 = if coins >= rule.Coins then WHITE else MUTED
			row.Button.AutoButtonColor = true
		end
	end

	local owned = decode(localPlayer, "OwnedColors")
	local equipped = localPlayer:GetAttribute("SignatureColor")
	for id, swatch in refs.Swatches do
		local color = ProgressionConfig.Colors[id]
		local has = table.find(owned, id) ~= nil
		swatch.Button.Text = if has then "" else tostring(color.Cost)
		swatch.Stroke.Color = if equipped == id then WHITE else MUTED
		swatch.Stroke.Thickness = if equipped == id then 4 else 1
		swatch.Button.BackgroundTransparency = if has then 0 else 0.55
	end

	refs.Number.Text = `#{localPlayer:GetAttribute("ShirtNumber") or 10}`
end

local function refreshRankings()
	for _, board in ProgressionConfig.Leaderboards.Boards do
		local entries = decode(Leaderboards, board.Id)
		local lines = {}
		for _, entry in entries do
			if type(entry) == "table" then
				table.insert(lines, `{entry.rank}. {entry.name}  {entry.value}`)
			end
		end
		refs[`Board_{board.Id}`].Text = if #lines > 0 then table.concat(lines, "\n") else "No entries yet"
	end
end

local function refresh()
	if not gui or not gui.Enabled then
		return
	end
	if currentTab == "PROFILE" then
		refreshProfile()
	elseif currentTab == "SHOP" then
		refreshShop()
	else
		refreshRankings()
	end
end

local function showTab(name: string)
	currentTab = name
	for tabName, frame in tabs do
		frame.Visible = tabName == name
		local tabStroke = tabButtons[tabName]:FindFirstChildOfClass("UIStroke") :: UIStroke
		tabStroke.Color = if tabName == name then GOLD else MUTED
		tabStroke.Thickness = if tabName == name then 2 else 1
	end
	refresh()
end

-- Build -------------------------------------------------------------------------------------

local function buildProfileTab(frame: Frame)
	refs.Level = text(frame, "LEVEL 1", UDim2.fromOffset(0, 0), UDim2.fromOffset(260, 40), FONT, GOLD)
	refs.Coins = text(frame, "", UDim2.fromOffset(300, 8), UDim2.fromOffset(280, 24), FONT_BODY, GOLD)
	refs.Coins.TextXAlignment = Enum.TextXAlignment.Right

	local xpBack = Instance.new("Frame")
	xpBack.Position = UDim2.fromOffset(0, 46)
	xpBack.Size = UDim2.fromOffset(580, 14)
	xpBack.BackgroundColor3 = CARD
	corner(xpBack, 7)
	local xpFill = Instance.new("Frame")
	xpFill.Size = UDim2.fromScale(0, 1)
	xpFill.BackgroundColor3 = BLUE
	corner(xpFill, 7)
	xpFill.Parent = xpBack
	xpBack.Parent = frame
	refs.XpFill = xpFill
	refs.XpText = text(frame, "", UDim2.fromOffset(0, 64), UDim2.fromOffset(300, 16), FONT_BODY, MUTED)

	text(frame, "CAREER", UDim2.fromOffset(0, 92), UDim2.fromOffset(200, 18), FONT, MUTED)
	local function statRow(index: number, labelText: string, key: string)
		local column = (index - 1) % 2
		local line = (index - 1) // 2
		local x = column * 300
		local y = 116 + line * 26
		text(frame, labelText, UDim2.fromOffset(x, y), UDim2.fromOffset(170, 20), FONT_BODY, MUTED)
		local value = text(frame, "0", UDim2.fromOffset(x + 170, y), UDim2.fromOffset(110, 20), FONT)
		value.TextXAlignment = Enum.TextXAlignment.Right
		refs[key] = value
	end
	for index, row in STAT_ROWS do
		statRow(index, row[1], `Stat_{row[2]}`)
	end
	statRow(#STAT_ROWS + 1, "Win rate", "WinRate")
	statRow(#STAT_ROWS + 2, "Favourite ability", "Favourite")
	-- Ability names are long: give this value more room.
	refs.Favourite.Position -= UDim2.fromOffset(80, 0)
	refs.Favourite.Size = UDim2.fromOffset(190, 20)

	refs.DataStatus = text(frame, "", UDim2.fromOffset(0, 286), UDim2.fromOffset(580, 16), FONT_BODY, MUTED)
end

local function buildShopTab(frame: Frame)
	refs.ShopCoins = text(frame, "", UDim2.fromOffset(300, 0), UDim2.fromOffset(280, 22), FONT_BODY, GOLD)
	refs.ShopCoins.TextXAlignment = Enum.TextXAlignment.Right
	text(frame, "ABILITIES", UDim2.fromOffset(0, 0), UDim2.fromOffset(200, 18), FONT, MUTED)

	-- Sorted by unlock level.
	local ids = {}
	for id in ProgressionConfig.Unlocks do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		return ProgressionConfig.Unlocks[a].Level < ProgressionConfig.Unlocks[b].Level
	end)
	refs.UnlockRows = {}
	for index, id in ids do
		local rule = ProgressionConfig.Unlocks[id]
		local y = 26 + (index - 1) * 34
		local kind = if AbilityConfig.Ultimates[id] then "Ultimate" else "Ability"
		text(
			frame,
			`{nameOf(id)}  ·  {kind}  ·  free at level {rule.Level}`,
			UDim2.fromOffset(0, y + 5),
			UDim2.fromOffset(400, 18)
		)
		local unlockButton = button(frame, "", UDim2.fromOffset(430, y), UDim2.fromOffset(150, 28))
		unlockButton.Activated:Connect(function()
			if not isUnlocked(id) then
				ProfileRemote:FireServer("UnlockAbility", id)
			end
		end)
		refs.UnlockRows[id] = { Button = unlockButton }
	end

	local colorY = 26 + #ids * 34 + 10
	text(frame, "SIGNATURE COLOUR (ability trails)", UDim2.fromOffset(0, colorY), UDim2.fromOffset(400, 18), FONT, MUTED)
	local colorIds = {}
	for id in ProgressionConfig.Colors do
		table.insert(colorIds, id)
	end
	table.sort(colorIds, function(a, b)
		return ProgressionConfig.Colors[a].Order < ProgressionConfig.Colors[b].Order
	end)
	refs.Swatches = {}
	for index, id in colorIds do
		local color = ProgressionConfig.Colors[id]
		local swatch = button(frame, "", UDim2.fromOffset((index - 1) * 64, colorY + 26), UDim2.fromOffset(54, 40))
		swatch.BackgroundColor3 = color.Color
		swatch.TextColor3 = Color3.new(0, 0, 0)
		swatch.Font = FONT
		local swatchStroke = swatch:FindFirstChildOfClass("UIStroke") :: UIStroke
		swatch.Activated:Connect(function()
			local owned = table.find(decode(localPlayer, "OwnedColors"), id) ~= nil
			ProfileRemote:FireServer(if owned then "SetColor" else "BuyColor", id)
		end)
		refs.Swatches[id] = { Button = swatch, Stroke = swatchStroke }
	end

	text(frame, "SHIRT NUMBER", UDim2.fromOffset(410, colorY), UDim2.fromOffset(170, 18), FONT, MUTED)
	local minus = button(frame, "-", UDim2.fromOffset(410, colorY + 26), UDim2.fromOffset(40, 40))
	refs.Number = text(frame, "#10", UDim2.fromOffset(455, colorY + 30), UDim2.fromOffset(80, 32), FONT)
	refs.Number.TextXAlignment = Enum.TextXAlignment.Center
	local plus = button(frame, "+", UDim2.fromOffset(540, colorY + 26), UDim2.fromOffset(40, 40))
	local function changeNumber(delta: number)
		local current = localPlayer:GetAttribute("ShirtNumber") or 10
		local wanted = math.clamp(current + delta, ProgressionConfig.ShirtNumberMin, ProgressionConfig.ShirtNumberMax)
		if wanted ~= current then
			ProfileRemote:FireServer("SetNumber", wanted)
		end
	end
	minus.Activated:Connect(function()
		changeNumber(-1)
	end)
	plus.Activated:Connect(function()
		changeNumber(1)
	end)

	refs.ShopMessage = text(frame, "", UDim2.fromOffset(0, 286), UDim2.fromOffset(580, 16))
end

local function buildRankingsTab(frame: Frame)
	for index, board in ProgressionConfig.Leaderboards.Boards do
		local x = (index - 1) * 196
		text(frame, board.Title, UDim2.fromOffset(x, 0), UDim2.fromOffset(186, 20), FONT, GOLD)
		local list = text(frame, "", UDim2.fromOffset(x, 28), UDim2.fromOffset(186, 250))
		list.TextScaled = false
		list.TextSize = 15
		list.TextWrapped = true
		list.TextYAlignment = Enum.TextYAlignment.Top
		refs[`Board_{board.Id}`] = list
	end
	text(
		frame,
		`Updated every {ProgressionConfig.Leaderboards.RefreshSeconds // 60} minutes.`,
		UDim2.fromOffset(0, 286),
		UDim2.fromOffset(580, 16),
		FONT_BODY,
		MUTED
	)
end

local function buildMenu(playerGui: Instance)
	gui = Instance.new("ScreenGui")
	gui.Name = "ProfileMenu"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 11
	gui.Enabled = false
	refs.MenuScale = Instance.new("UIScale")
	refs.MenuScale.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(620, 400)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.05
	corner(panel, 12)
	stroke(panel, BLUE, 2)

	for index, name in { "PROFILE", "SHOP", "RANKINGS" } do
		local tabButton = button(panel, name, UDim2.fromOffset(20 + (index - 1) * 130, 16), UDim2.fromOffset(120, 32))
		tabButton.Font = FONT
		tabButton.Activated:Connect(function()
			showTab(name)
		end)
		tabButtons[name] = tabButton

		local frame = Instance.new("Frame")
		frame.Name = name
		frame.BackgroundTransparency = 1
		frame.Position = UDim2.fromOffset(20, 66)
		frame.Size = UDim2.fromOffset(580, 314)
		frame.Visible = false
		frame.Parent = panel
		tabs[name] = frame
	end
	buildProfileTab(tabs.PROFILE)
	buildShopTab(tabs.SHOP)
	buildRankingsTab(tabs.RANKINGS)

	local close = button(panel, "X", UDim2.fromOffset(566, 16), UDim2.fromOffset(34, 32))
	close.Font = FONT
	close.Activated:Connect(function()
		ProfileController.SetOpen(false)
	end)

	panel.Parent = gui
	gui.Parent = playerGui
	UiFx.bindButtons(gui)
end

local function buildRewards(playerGui: Instance)
	rewardsGui = Instance.new("ScreenGui")
	rewardsGui.Name = "MatchRewards"
	rewardsGui.ResetOnSpawn = false
	rewardsGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	rewardsGui.DisplayOrder = 5
	rewardsGui.Enabled = false
	refs.RewardsScale = Instance.new("UIScale")
	refs.RewardsScale.Parent = rewardsGui

	local card = Instance.new("Frame")
	card.Name = "Card"
	card.AnchorPoint = Vector2.new(0.5, 0)
	-- Below the results panel, which is tall enough for 11 players a side.
	card.Position = UDim2.fromScale(0.5, 0.565)
	card.Size = UDim2.fromOffset(460, 190)
	card.BackgroundColor3 = PANEL
	card.BackgroundTransparency = 0.08
	corner(card, 12)
	refs.RewardsStroke = stroke(card, GOLD, 2)

	local function line(y: number, height: number, font: Enum.Font?, color: Color3?): TextLabel
		local l = text(card, "", UDim2.fromOffset(16, y), UDim2.fromOffset(428, height), font, color)
		l.TextXAlignment = Enum.TextXAlignment.Center
		return l
	end
	refs.RewardsTitle = line(12, 30, FONT)
	refs.RewardsGain = line(48, 26, FONT, GOLD)
	refs.RewardsLevel = line(80, 22, FONT_BODY, GOOD)
	refs.RewardsEvents = line(108, 36, FONT_BODY, MUTED)
	refs.RewardsEvents.TextWrapped = true
	refs.RewardsNote = line(152, 22, FONT_BODY, MUTED)
	refs.RewardsNote.TextWrapped = true

	card.Parent = rewardsGui
	rewardsGui.Parent = playerGui
end

local function showRewards(summary: any)
	if type(summary) ~= "table" then
		return
	end
	local rating = if type(summary.rating) == "number" then string.format("%.1f", summary.rating) else "-"
	local title = `{string.upper(tostring(summary.outcome or ""))}  ·  RATING {rating}`
	if summary.mvp then
		title ..= "  ·  MVP"
	end
	refs.RewardsTitle.Text = title
	refs.RewardsStroke.Color = if summary.mvp then GOLD else BLUE

	local eventParts = {}
	if type(summary.events) == "table" then
		for _, pair in EVENT_LABELS do
			local count = summary.events[pair[1]]
			if type(count) == "number" and count > 0 then
				table.insert(eventParts, `{pair[2]} {count}`)
			end
		end
	end
	refs.RewardsEvents.Text = if #eventParts > 0 then table.concat(eventParts, "  ·  ") else "No recorded actions"

	if summary.eligible then
		refs.RewardsGain.Text = `+{summary.xp} XP    +{(summary.coins or 0) + (summary.levelUpCoins or 0)} coins`
		local levelText = ""
		if (summary.levelAfter or 0) > (summary.levelBefore or 0) then
			levelText = `LEVEL UP!  {summary.levelBefore} -> {summary.levelAfter}`
			if type(summary.unlocked) == "table" and #summary.unlocked > 0 then
				levelText ..= `   Unlocked: {table.concat(summary.unlocked, ", ")}`
			end
		end
		refs.RewardsLevel.Text = levelText
		refs.RewardsNote.Text = if summary.saved then "" else "Not saved: the data store is unavailable this session."
		refs.RewardsNote.TextColor3 = ERROR
	else
		refs.RewardsGain.Text = "No rewards this match"
		refs.RewardsLevel.Text = ""
		refs.RewardsNote.Text = tostring(summary.reason or "")
		refs.RewardsNote.TextColor3 = MUTED
	end

	rewardsToken += 1
	local token = rewardsToken
	rewardsGui.Enabled = true
	task.delay(GameConfig.ResultsSeconds, function()
		if rewardsToken == token then
			rewardsGui.Enabled = false
		end
	end)
end

-- Public ------------------------------------------------------------------------------------

function ProfileController.SetOpen(open: boolean)
	if sounds and open ~= gui.Enabled then
		sounds.Play(if open then "UiOpen" else "UiClose")
	end
	gui.Enabled = open
	if open then
		refs.ShopMessage.Text = ""
		showTab(currentTab)
	end
end

function ProfileController.Toggle()
	ProfileController.SetOpen(not gui.Enabled)
end

function ProfileController.Start(ctx)
	sounds = ctx.Sound
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	buildMenu(playerGui)
	buildRewards(playerGui)

	local camera = Workspace.CurrentCamera
	local function rescale()
		local viewport = camera.ViewportSize
		local scale = math.clamp(math.min(viewport.X / 660, viewport.Y / 440), 0.5, 1.2)
		refs.MenuScale.Scale = scale
		refs.RewardsScale.Scale = scale
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	rescale()

	ContextActionService:BindAction("ES_Profile", function(_name, state)
		if state == Enum.UserInputState.Begin then
			ProfileController.Toggle()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.P, Enum.KeyCode.DPadUp)
	ctx.HUD.GetAbilityButtons().Profile.Activated:Connect(ProfileController.Toggle)

	ProfileRemote.OnClientEvent:Connect(function(kind: string, ok: any, message: any)
		if kind == "Result" then
			refs.ShopMessage.Text = if type(message) == "string" then message else ""
			refs.ShopMessage.TextColor3 = if ok then GOOD else ERROR
			if not ok then
				sounds.Play("UiError")
			end
			refresh()
		end
	end)
	MatchRemote.OnClientEvent:Connect(function(kind: string, data: any)
		if kind == "Rewards" then
			showRewards(data)
		end
	end)

	localPlayer.AttributeChanged:Connect(refresh)
	Leaderboards.AttributeChanged:Connect(refresh)
end

return ProfileController
