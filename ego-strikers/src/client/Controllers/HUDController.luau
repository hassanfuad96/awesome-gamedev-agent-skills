-- In-match HUD: score and timer (top), banners (centre), stamina / charge / EGO (bottom),
-- touch buttons (bottom right, touch devices only) and key hints (keyboard only).
--
-- Also: the match feed under the scoreboard (goals, tackles, Awakenings) and the full-screen
-- flash used by goal and Awakening effects.
--
-- Built from code so the project needs no place file. To replace it with authored UI, build
-- a ScreenGui with the same element names and point `refs` at those instances instead.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local GameConfig = require(Shared.Config.GameConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)

local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchRemote = Remotes:WaitForChild("MatchRemote")
local BallRemote = Remotes:WaitForChild("BallRemote")
local AbilityRemote = Remotes:WaitForChild("AbilityRemote")

local FEED_LINES = 3
local FEED_SECONDS = 5
local LOW_TIME_SECONDS = 30
local LOW_STAMINA_FRACTION = 0.2
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local localPlayer = Players.LocalPlayer

local COLORS = {
	Panel = Color3.fromRGB(10, 12, 18),
	Blue = Color3.fromRGB(0, 140, 255),
	Red = Color3.fromRGB(255, 60, 70),
	White = Color3.fromRGB(240, 244, 255),
	Muted = Color3.fromRGB(120, 130, 150),
	Charge = Color3.fromRGB(255, 210, 60),
	Ego = Color3.fromRGB(255, 200, 40),
	Overcharge = Color3.fromRGB(255, 90, 60),
}
local FONT = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamBold

local HUDController = {}

local context
local gui: ScreenGui
local refs: { [string]: any } = {}
local touchButtons: { [string]: TextButton }? = nil
local abilityButtons = {
	Slots = {} :: { TextButton },
	Ego = (nil :: any) :: TextButton,
	Loadout = (nil :: any) :: TextButton,
	Profile = (nil :: any) :: TextButton,
	Settings = (nil :: any) :: TextButton,
}
local bannerUntil = 0
local lastScoreText = ""
local lastCountdown = -1

-- Small builders --------------------------------------------------------------------------

local function corner(parent: Instance, radius: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 8)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function label(parent: Instance, name: string, text: string, size: UDim2, position: UDim2, font: Enum.Font?): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position
	l.Font = font or FONT_BODY
	l.Text = text
	l.TextColor3 = COLORS.White
	l.TextScaled = true
	l.Parent = parent
	return l
end

local function bar(parent: Instance, name: string, color: Color3, position: UDim2, width: number): (Frame, Frame)
	local back = Instance.new("Frame")
	back.Name = name
	back.AnchorPoint = Vector2.new(0.5, 1)
	back.Position = position
	back.Size = UDim2.fromOffset(width, 12)
	back.BackgroundColor3 = COLORS.Panel
	back.BackgroundTransparency = 0.25
	corner(back, 6)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	corner(fill, 6)
	fill.Parent = back
	back.Parent = parent
	return back, fill
end

local function touchButton(parent: Instance, name: string, text: string, size: number, position: UDim2, color: Color3): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.AnchorPoint = Vector2.new(0.5, 0.5)
	b.Size = UDim2.fromOffset(size, size)
	b.Position = position
	b.BackgroundColor3 = COLORS.Panel
	b.BackgroundTransparency = 0.2
	b.AutoButtonColor = true
	b.Font = FONT
	b.Text = text
	b.TextColor3 = COLORS.White
	b.TextScaled = true
	corner(b, size // 2)
	stroke(b, color, 3)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.18, 0)
	padding.PaddingRight = UDim.new(0.18, 0)
	padding.PaddingTop = UDim.new(0.3, 0)
	padding.PaddingBottom = UDim.new(0.3, 0)
	padding.Parent = b
	b.Parent = parent
	return b
end

-- Build -----------------------------------------------------------------------------------

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "MatchHUD"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local scale = Instance.new("UIScale")
	scale.Parent = gui
	refs.Scale = scale

	-- Scoreboard: a broadcast-style strip in the top-left corner, below Roblox's own
	-- buttons.  [ clock ][| BLU ][ 0 ][ 0 ][ RED |]  phase
	local board = Instance.new("Frame")
	board.Name = "Scoreboard"
	board.Position = UDim2.fromOffset(12, 58)
	board.Size = UDim2.fromOffset(400, 50)
	board.BackgroundTransparency = 1

	local function block(name: string, x: number, width: number, color: Color3, transparency: number): Frame
		local f = Instance.new("Frame")
		f.Name = name
		f.Position = UDim2.fromOffset(x, 0)
		f.Size = UDim2.fromOffset(width, 34)
		f.BackgroundColor3 = color
		f.BackgroundTransparency = transparency
		f.BorderSizePixel = 0
		f.Parent = board
		return f
	end
	local function abbreviation(teamName: string): string
		return string.upper(string.sub(teamName, 1, 3))
	end
	local DARK_TEXT = Color3.fromRGB(14, 16, 24)

	local clock = block("Clock", 0, 62, COLORS.Panel, 0.05)
	refs.Timer = label(clock, "Timer", "5:00", UDim2.new(1, -10, 1, -12), UDim2.fromOffset(5, 6), FONT)

	block("BlueBar", 64, 6, COLORS.Blue, 0)
	local blueName = block("BlueTeam", 70, 70, COLORS.Panel, 0.05)
	refs.BlueName = label(blueName, "BlueName", abbreviation(GameConfig.Teams[1].Name), UDim2.new(1, -12, 1, -14), UDim2.fromOffset(6, 7), FONT)

	-- Both scores share one frame so a goal can pulse them together.
	local scores = block("Scores", 140, 76, COLORS.White, 0)
	refs.ScoreScale = Instance.new("UIScale")
	refs.ScoreScale.Parent = scores
	refs.ScoreBlue = label(scores, "ScoreBlue", "0", UDim2.new(0.5, -6, 1, -8), UDim2.fromOffset(3, 4), FONT)
	refs.ScoreBlue.TextColor3 = DARK_TEXT
	refs.ScoreRed = label(scores, "ScoreRed", "0", UDim2.new(0.5, -6, 1, -8), UDim2.new(0.5, 3, 0, 4), FONT)
	refs.ScoreRed.TextColor3 = DARK_TEXT
	local divider = Instance.new("Frame")
	divider.AnchorPoint = Vector2.new(0.5, 0.5)
	divider.Position = UDim2.fromScale(0.5, 0.5)
	divider.Size = UDim2.new(0, 2, 0.6, 0)
	divider.BackgroundColor3 = DARK_TEXT
	divider.BackgroundTransparency = 0.6
	divider.BorderSizePixel = 0
	divider.Parent = scores

	local redName = block("RedTeam", 216, 70, COLORS.Panel, 0.05)
	refs.RedName = label(redName, "RedName", abbreviation(GameConfig.Teams[2].Name), UDim2.new(1, -12, 1, -14), UDim2.fromOffset(6, 7), FONT)
	block("RedBar", 286, 6, COLORS.Red, 0)

	-- Phase tag (KICKOFF, GOAL, PRACTICE...) to the right; hidden while play is on.
	local phaseTag = block("PhaseTag", 296, 100, COLORS.Ego, 0)
	refs.PhaseTag = phaseTag
	refs.Phase = label(phaseTag, "Phase", "", UDim2.new(1, -10, 1, -16), UDim2.fromOffset(5, 8), FONT)
	refs.Phase.TextColor3 = DARK_TEXT

	-- Which side you are on, under the strip.
	refs.TeamTag = label(board, "TeamTag", "", UDim2.fromOffset(200, 12), UDim2.fromOffset(2, 37))
	refs.TeamTag.TextXAlignment = Enum.TextXAlignment.Left
	refs.TeamTag.TextStrokeTransparency = 0.5
	board.Parent = gui

	-- Match feed: the last few events, newest at the bottom.
	local feed = Instance.new("Frame")
	feed.Name = "Feed"
	feed.AnchorPoint = Vector2.new(0.5, 0)
	feed.Position = UDim2.new(0.5, 0, 0, 10)
	feed.Size = UDim2.fromOffset(420, FEED_LINES * 18)
	feed.BackgroundTransparency = 1
	local feedLayout = Instance.new("UIListLayout")
	feedLayout.SortOrder = Enum.SortOrder.LayoutOrder
	feedLayout.Padding = UDim.new(0, 2)
	feedLayout.Parent = feed
	feed.Parent = gui
	refs.Feed = feed

	-- Centre banner
	local banner = Instance.new("Frame")
	banner.Name = "Banner"
	banner.AnchorPoint = Vector2.new(0.5, 0.5)
	banner.Position = UDim2.fromScale(0.5, 0.32)
	banner.Size = UDim2.fromOffset(520, 130)
	banner.BackgroundTransparency = 1
	banner.Visible = false
	-- A dark band across the whole screen behind the text, edged in the banner's colour.
	local strip = Instance.new("Frame")
	strip.Name = "Strip"
	strip.AnchorPoint = Vector2.new(0.5, 0.5)
	strip.Position = UDim2.fromScale(0.5, 0.5)
	strip.Size = UDim2.fromOffset(4000, 140)
	strip.BackgroundColor3 = COLORS.Panel
	strip.BackgroundTransparency = 0.35
	strip.BorderSizePixel = 0
	strip.ZIndex = 0
	for _, y in { 0, 1 } do
		local line = Instance.new("Frame")
		line.Name = if y == 0 then "TopLine" else "BottomLine"
		line.AnchorPoint = Vector2.new(0, y)
		line.Position = UDim2.fromScale(0, y)
		line.Size = UDim2.new(1, 0, 0, 4)
		line.BackgroundColor3 = COLORS.White
		line.BorderSizePixel = 0
		line.Parent = strip
	end
	strip.Parent = banner
	refs.BannerStrip = strip
	refs.BannerTitle = label(banner, "Title", "", UDim2.new(1, 0, 0, 84), UDim2.fromOffset(0, 0), FONT)
	refs.BannerTitle.ZIndex = 2
	refs.BannerTitle.TextStrokeTransparency = 0.2
	refs.BannerSub = label(banner, "Subtitle", "", UDim2.new(1, 0, 0, 30), UDim2.fromOffset(0, 90))
	refs.BannerSub.TextStrokeTransparency = 0.4
	refs.BannerSub.ZIndex = 2
	refs.BannerScale = Instance.new("UIScale")
	refs.BannerScale.Parent = banner
	banner.Parent = gui
	refs.Banner = banner

	-- Bottom bars
	local bottom = Instance.new("Frame")
	bottom.Name = "Bottom"
	bottom.AnchorPoint = Vector2.new(0.5, 1)
	bottom.Position = UDim2.new(0.5, 0, 1, -10)
	bottom.Size = UDim2.fromOffset(300, 90)
	bottom.BackgroundTransparency = 1
	local _, staminaFill = bar(bottom, "Stamina", COLORS.Blue, UDim2.new(0.5, 0, 1, -24), 260)
	refs.StaminaFill = staminaFill
	label(bottom, "StaminaLabel", "STAMINA", UDim2.fromOffset(80, 12), UDim2.new(0.5, -130, 1, -40))
	local _, egoFill = bar(bottom, "Ego", COLORS.Ego, UDim2.new(0.5, 0, 1, -2), 260)
	egoFill.Size = UDim2.fromScale(0, 1)
	refs.EgoFill = egoFill
	refs.EgoLabel = label(bottom, "EgoLabel", "EGO 0%", UDim2.fromOffset(260, 12), UDim2.new(0.5, -130, 1, -18))
	refs.EgoLabel.TextXAlignment = Enum.TextXAlignment.Left
	refs.EgoLabel.TextColor3 = COLORS.Ego
	local chargeBack, chargeFill = bar(bottom, "Charge", COLORS.Charge, UDim2.new(0.5, 0, 1, -56), 200)
	chargeBack.Visible = false
	refs.ChargeBack = chargeBack
	refs.ChargeFill = chargeFill
	-- Sweet-spot marker on the charge bar.
	local marker = Instance.new("Frame")
	marker.Name = "SweetSpot"
	marker.AnchorPoint = Vector2.new(0.5, 0)
	marker.Position = UDim2.fromScale(BalanceConfig.Shot.SweetSpotEnd, 0)
	marker.Size = UDim2.new(0, 2, 1, 0)
	marker.BackgroundColor3 = COLORS.White
	marker.BorderSizePixel = 0
	marker.ZIndex = 2
	marker.Parent = chargeBack
	refs.KeeperHint = label(bottom, "KeeperHint", "", UDim2.fromOffset(460, 14), UDim2.new(0.5, -230, 1, -192))
	refs.KeeperHint.TextColor3 = COLORS.Charge
	refs.KeeperHint.TextStrokeTransparency = 0.5
	bottom.Parent = gui

	-- Touch controls (right side; the left side is the default thumbstick)
	if UserInputService.TouchEnabled then
		local pad = Instance.new("Frame")
		pad.Name = "TouchButtons"
		pad.AnchorPoint = Vector2.new(1, 1)
		pad.Position = UDim2.new(1, -16, 1, -16)
		pad.Size = UDim2.fromOffset(260, 260)
		pad.BackgroundTransparency = 1
		touchButtons = {
			Shoot = touchButton(pad, "Shoot", "SHOOT", 118, UDim2.fromOffset(190, 190), COLORS.Blue),
			Pass = touchButton(pad, "Pass", "PASS", 80, UDim2.fromOffset(80, 210), COLORS.White),
			Tackle = touchButton(pad, "Tackle", "TACKLE", 80, UDim2.fromOffset(200, 72), COLORS.Red),
			Sprint = touchButton(pad, "Sprint", "SPRINT", 68, UDim2.fromOffset(92, 118), COLORS.Charge),
			Jump = touchButton(pad, "Jump", "JUMP", 64, UDim2.fromOffset(112, 40), COLORS.White),
			BallCam = touchButton(gui, "BallCam", "BALL CAM", 58, UDim2.new(1, -46, 0, 104), COLORS.White),
		}
		pad.Parent = gui
	end

	-- Ability tiles + EGO button. A row above the bars on PC; a column beside the touch pad.
	local isTouch = UserInputService.TouchEnabled
	local abilityFrame = Instance.new("Frame")
	abilityFrame.Name = "Abilities"
	abilityFrame.BackgroundTransparency = 1
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 8)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	if isTouch then
		layout.FillDirection = Enum.FillDirection.Vertical
		abilityFrame.AnchorPoint = Vector2.new(1, 1)
		abilityFrame.Position = UDim2.new(1, -286, 1, -16)
		abilityFrame.Size = UDim2.fromOffset(62, 5 * 62 + 4 * 8)
	else
		layout.FillDirection = Enum.FillDirection.Horizontal
		abilityFrame.AnchorPoint = Vector2.new(0.5, 1)
		abilityFrame.Position = UDim2.new(0.5, 0, 1, -104)
		abilityFrame.Size = UDim2.fromOffset(5 * 62 + 4 * 8, 62)
	end
	layout.Parent = abilityFrame

	local function tile(order: number, keyText: string): TextButton
		local b = Instance.new("TextButton")
		b.Name = `Tile{order}`
		b.LayoutOrder = order
		b.Size = UDim2.fromOffset(62, 62)
		b.BackgroundColor3 = COLORS.Panel
		b.BackgroundTransparency = 0.15
		b.Text = ""
		b.AutoButtonColor = true
		corner(b, 10)
		stroke(b, COLORS.Muted, 2)
		local name = label(b, "AbilityName", "", UDim2.new(1, -6, 0, 16), UDim2.new(0, 3, 1, -19), FONT)
		name.Name = "AbilityName"
		local cooldown = label(b, "Cooldown", "", UDim2.new(1, 0, 0, 30), UDim2.fromOffset(0, 10), FONT)
		cooldown.Name = "Cooldown"
		if not isTouch then
			local key = label(b, "Key", keyText, UDim2.fromOffset(16, 14), UDim2.fromOffset(4, 3))
			key.TextColor3 = COLORS.Muted
		end
		b.Parent = abilityFrame
		return b
	end
	for slot, slotInfo in AbilityConfig.Slots do
		abilityButtons.Slots[slot] = tile(slot, slotInfo.Key)
	end
	local egoButton = tile(#AbilityConfig.Slots + 1, AbilityConfig.UltimateKey)
	egoButton.Name = "EgoButton"
	;(egoButton:FindFirstChild("AbilityName") :: TextLabel).Text = "EGO"
	abilityButtons.Ego = egoButton
	abilityFrame.Parent = gui

	local loadoutButton = Instance.new("TextButton")
	loadoutButton.Name = "LoadoutButton"
	-- Left edge, below Roblox's own top bar (menu and chat icons).
	loadoutButton.Position = UDim2.fromOffset(12, 108)
	loadoutButton.Size = UDim2.fromOffset(120, 34)
	loadoutButton.BackgroundColor3 = COLORS.Panel
	loadoutButton.BackgroundTransparency = 0.15
	loadoutButton.Font = FONT
	loadoutButton.TextScaled = true
	loadoutButton.TextColor3 = COLORS.White
	loadoutButton.Text = if isTouch then "LOADOUT" else "LOADOUT (L)"
	corner(loadoutButton, 8)
	stroke(loadoutButton, COLORS.Ego, 2)
	local loadoutPadding = Instance.new("UIPadding")
	loadoutPadding.PaddingTop = UDim.new(0, 6)
	loadoutPadding.PaddingBottom = UDim.new(0, 6)
	loadoutPadding.Parent = loadoutButton
	loadoutButton.Parent = gui
	abilityButtons.Loadout = loadoutButton

	local profileButton = loadoutButton:Clone()
	profileButton.Name = "ProfileButton"
	profileButton.Position = loadoutButton.Position + UDim2.fromOffset(0, 40)
	profileButton.Text = if isTouch then "PROFILE" else "PROFILE (P)"
	;(profileButton:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = COLORS.Blue
	profileButton.Parent = gui
	abilityButtons.Profile = profileButton

	local settingsButton = loadoutButton:Clone()
	settingsButton.Name = "SettingsButton"
	settingsButton.Position = loadoutButton.Position + UDim2.fromOffset(0, 80)
	settingsButton.Text = if isTouch then "SETTINGS" else "SETTINGS (O)"
	;(settingsButton:FindFirstChildOfClass("UIStroke") :: UIStroke).Color = COLORS.Muted
	settingsButton.Parent = gui
	abilityButtons.Settings = settingsButton
	-- Press feedback and click sound for the menu buttons (not the gameplay buttons).
	for _, menuButton in { loadoutButton, profileButton, settingsButton } do
		UiFx.bindButton(menuButton)
	end

	-- Level and coins badge (top left).
	refs.Badge = label(gui, "Badge", "", UDim2.fromOffset(260, 20), UDim2.fromOffset(12, 64), FONT)
	refs.Badge.TextXAlignment = Enum.TextXAlignment.Left
	refs.Badge.TextColor3 = COLORS.Ego
	refs.Badge.TextStrokeTransparency = 0.5
	refs.SaveWarning = label(gui, "SaveWarning", "", UDim2.fromOffset(260, 14), UDim2.fromOffset(12, 88))
	refs.SaveWarning.TextXAlignment = Enum.TextXAlignment.Left
	refs.SaveWarning.TextColor3 = COLORS.Red

	-- Keyboard hints
	if UserInputService.KeyboardEnabled then
		local hint = label(
			gui,
			"KeyHints",
			"Hold LMB/F shoot  ·  E pass  ·  R tackle  ·  Shift sprint  ·  Q Z X V abilities  ·  G Awaken  ·  C ball cam  ·  L loadout  ·  P profile  ·  O settings  ·  M find match",
			UDim2.fromOffset(1040, 18),
			UDim2.new(0, 12, 1, -28)
		)
		hint.TextXAlignment = Enum.TextXAlignment.Left
		hint.TextColor3 = COLORS.Muted
	end

	gui.Parent = localPlayer:WaitForChild("PlayerGui")

	-- Full-screen flash. Its own ScreenGui, so the HUD's UIScale does not shrink it.
	local flashGui = Instance.new("ScreenGui")
	flashGui.Name = "ScreenFlash"
	flashGui.ResetOnSpawn = false
	flashGui.IgnoreGuiInset = true
	flashGui.DisplayOrder = 20
	local flash = Instance.new("Frame")
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Active = false
	flash.Parent = flashGui
	flashGui.Parent = localPlayer:WaitForChild("PlayerGui")
	refs.Flash = flash
end

-- Updates ---------------------------------------------------------------------------------

local function formatTime(seconds: number): string
	seconds = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function updateAbilities()
	local abilityController = context.Ability
	for slot, button in abilityButtons.Slots do
		local id = abilityController.GetAbilityId(slot)
		local ability = id and AbilityConfig.Abilities[id]
		local nameLabel = button:FindFirstChild("AbilityName") :: TextLabel
		local cooldownLabel = button:FindFirstChild("Cooldown") :: TextLabel
		local buttonStroke = button:FindFirstChildOfClass("UIStroke") :: UIStroke
		nameLabel.Text = if ability then ability.Short else "-"
		buttonStroke.Color = if ability then ability.Color else COLORS.Muted

		local remaining = abilityController.GetCooldownRemaining(slot)
		cooldownLabel.Text = if remaining > 0 then tostring(math.ceil(remaining)) else ""
		local blocked = abilityController.GetBlockReason(slot) ~= nil
		nameLabel.TextTransparency = if blocked then 0.55 else 0
		button.BackgroundTransparency = if blocked then 0.45 else 0.1
	end

	-- EGO meter and button.
	local ego = localPlayer:GetAttribute("Ego") or 0
	local max = AbilityConfig.Ego.MeterMax
	local awakened = localPlayer:GetAttribute("Awakened") == true
	local ultimateId = localPlayer:GetAttribute("Ultimate")
	local ultimate = AbilityConfig.Ultimates[ultimateId]
	local egoStroke = abilityButtons.Ego:FindFirstChildOfClass("UIStroke") :: UIStroke
	local egoCooldown = abilityButtons.Ego:FindFirstChild("Cooldown") :: TextLabel

	if awakened then
		local endsAt = localPlayer:GetAttribute("AwakeningEndsAt") or 0
		local left = math.max(0, endsAt - Workspace:GetServerTimeNow())
		refs.EgoFill.Size = UDim2.fromScale(math.clamp(left / AbilityConfig.Ego.AwakeningSeconds, 0, 1), 1)
		refs.EgoFill.BackgroundColor3 = if ultimate then ultimate.Color else COLORS.Ego
		refs.EgoLabel.Text = `AWAKENED · {if ultimate then ultimate.Name else ""} · {math.ceil(left)}s`
		egoCooldown.Text = tostring(math.ceil(left))
		egoStroke.Color = if ultimate then ultimate.Color else COLORS.Ego
	else
		local full = ego >= max
		local pulse = 0.5 + 0.5 * math.sin(os.clock() * 8)
		refs.EgoFill.Size = UDim2.fromScale(math.clamp(ego / max, 0, 1), 1)
		refs.EgoFill.BackgroundColor3 = if full then COLORS.Ego:Lerp(COLORS.White, pulse * 0.6) else COLORS.Ego
		local hint = if UserInputService.TouchEnabled then "tap EGO" else "press G"
		refs.EgoLabel.Text = if full
			then `EGO FULL · {hint} · {if ultimate then ultimate.Name else ""}`
			else `EGO {math.floor(ego / max * 100)}%`
		egoCooldown.Text = ""
		egoStroke.Color = if full then COLORS.Ego:Lerp(COLORS.White, pulse) else COLORS.Muted
	end
	abilityButtons.Ego.BackgroundTransparency = if context.Ability.CanAwaken() or awakened then 0.1 else 0.45
end

local function showBanner(title: string, subtitle: string, color: Color3, seconds: number)
	refs.BannerTitle.Text = title
	refs.BannerTitle.TextColor3 = color
	refs.BannerSub.Text = subtitle
	refs.BannerStrip.TopLine.BackgroundColor3 = color
	refs.BannerStrip.BottomLine.BackgroundColor3 = color
	refs.Banner.Visible = true
	bannerUntil = os.clock() + seconds
	UiFx.pulse(refs.BannerScale, 1.35)
end

local feedOrder = 0
local function addFeed(text: string, color: Color3)
	feedOrder += 1
	local line = label(refs.Feed, "Line", text, UDim2.new(1, 0, 0, 16), UDim2.fromOffset(0, 0))
	line.LayoutOrder = feedOrder
	line.TextColor3 = color
	line.TextStrokeTransparency = 0.5
	local lines = {}
	for _, child in refs.Feed:GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(lines, child)
		end
	end
	table.sort(lines, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for index = 1, #lines - FEED_LINES do
		lines[index]:Destroy()
	end
	task.delay(FEED_SECONDS, function()
		if line.Parent then
			local fade = TweenService:Create(line, TweenInfo.new(0.4), { TextTransparency = 1, TextStrokeTransparency = 1 })
			fade.Completed:Once(function()
				line:Destroy()
			end)
			fade:Play()
		end
	end)
end

local function displayName(userId: any): string
	local player = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
	return if player then player.DisplayName else "Someone"
end

local function playerColor(userId: any): Color3
	local player = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
	return if player and player.Team then player.Team.TeamColor.Color else COLORS.White
end

local function teamColor(teamName: string): Color3
	for _, team in GameConfig.Teams do
		if team.Name == teamName then
			return team.Color.Color
		end
	end
	return COLORS.White
end

local function onMatchEvent(kind: string, data: any)
	if kind == "Goal" and type(data) == "table" then
		local subtitle
		if data.ownGoalBy then
			subtitle = `Own goal by {data.ownGoalBy}`
		elseif data.scorer then
			subtitle = data.scorer
			if data.assist then
				subtitle ..= `  ·  assist {data.assist}`
			end
		else
			subtitle = ""
		end
		local title = if data.practice then "PRACTICE GOAL" else `{string.upper(data.scoringTeam)} SCORES!`
		showBanner(title, subtitle, teamColor(data.scoringTeam), if data.practice then 1.5 else 3)
		if not data.practice then
			addFeed(if data.ownGoalBy then `Own goal: {data.ownGoalBy}` else `GOAL  {data.scorer or data.scoringTeam}`, teamColor(data.scoringTeam))
		end
		if not data.practice then
			context.Camera.PlayGoalCinematic(data.scoringTeam)
		end
	end
	-- "MatchEnded" is shown by ResultsController.
end

local function update()
	local viewport = Workspace.CurrentCamera.ViewportSize
	refs.Scale.Scale = math.clamp(math.min(viewport.X, viewport.Y) / 720, 0.65, 1.3)

	local phase = MatchState:GetAttribute("Phase") or "Waiting"
	local endsAt = MatchState:GetAttribute("PhaseEndsAt") or 0
	local now = Workspace:GetServerTimeNow()

	local scoreText = `{MatchState:GetAttribute("ScoreBlue") or 0} - {MatchState:GetAttribute("ScoreRed") or 0}`
	if scoreText ~= lastScoreText then
		if lastScoreText ~= "" and scoreText ~= "0 - 0" then
			UiFx.pulse(refs.ScoreScale, 1.5, 0.5)
		end
		lastScoreText = scoreText
		refs.ScoreBlue.Text = tostring(MatchState:GetAttribute("ScoreBlue") or 0)
		refs.ScoreRed.Text = tostring(MatchState:GetAttribute("ScoreRed") or 0)
	end
	if phase == "Playing" then
		local left = endsAt - now
		refs.Timer.Text = formatTime(left)
		-- Last 30 seconds: the clock pulses red.
		refs.Timer.TextColor3 = if left <= LOW_TIME_SECONDS
			then COLORS.White:Lerp(COLORS.Red, 0.6 + 0.4 * math.sin(os.clock() * 6))
			else COLORS.White
	else
		refs.Timer.Text = formatTime(MatchState:GetAttribute("MatchRemaining") or GameConfig.MatchSeconds)
		refs.Timer.TextColor3 = COLORS.White
	end
	-- On a lobby server the warm-up never ends, so call it what it is.
	local inLobby = MatchState:GetAttribute("ServerRole") == "Lobby"
	local PHASE_NAMES = { Waiting = "WARM-UP", Countdown = "KICKOFF", GoalScored = "GOAL", Ended = "FULL TIME" }
	refs.Phase.Text = if phase == "Playing" then "" elseif inLobby then "PRACTICE" else (PHASE_NAMES[phase] or string.upper(phase))
	refs.PhaseTag.Visible = refs.Phase.Text ~= ""

	local team = localPlayer.Team
	refs.TeamTag.Text = if team then `YOU PLAY FOR {string.upper(team.Name)}` else "SPECTATOR"
	refs.TeamTag.TextColor3 = if team then team.TeamColor.Color else COLORS.Muted

	-- Countdown banner overrides others.
	if phase == "Countdown" then
		local left = math.ceil(endsAt - now)
		refs.BannerTitle.Text = if left > 0 then tostring(left) else "GO!"
		refs.BannerTitle.TextColor3 = COLORS.White
		refs.BannerStrip.TopLine.BackgroundColor3 = COLORS.White
		refs.BannerStrip.BottomLine.BackgroundColor3 = COLORS.White
		refs.BannerSub.Text = "Kickoff"
		refs.Banner.Visible = true
		bannerUntil = os.clock() + 0.6
		if left ~= lastCountdown then
			lastCountdown = left
			UiFx.pulse(refs.BannerScale, 1.4, 0.3)
		end
	elseif os.clock() > bannerUntil then
		refs.Banner.Visible = false
	end

	-- Stamina
	local stamina = localPlayer:GetAttribute("Stamina") or BalanceConfig.Stamina.Max
	local staminaFraction = math.clamp(stamina / BalanceConfig.Stamina.Max, 0, 1)
	refs.StaminaFill.Size = UDim2.fromScale(staminaFraction, 1)
	refs.StaminaFill.BackgroundColor3 = if staminaFraction < LOW_STAMINA_FRACTION then COLORS.Overcharge else COLORS.Blue

	-- Charge
	local charge = context.Input.GetChargeAlpha()
	refs.ChargeBack.Visible = charge ~= nil
	if charge then
		refs.ChargeFill.Size = UDim2.fromScale(charge, 1)
		refs.ChargeFill.BackgroundColor3 = if charge > BalanceConfig.Shot.SweetSpotEnd then COLORS.Overcharge else COLORS.Charge
	end

	updateAbilities()

	-- Goalkeeper hint: what the buttons do right now.
	local keeperHint = ""
	if localPlayer:GetAttribute("Goalkeeper") == true then
		local hasBall = context.Ball.LocalPlayerHasBall()
		if hasBall and context.Ball.IsHandHeld() then
			keeperHint = "IN YOUR HANDS  ·  pass = throw  ·  shoot = punt  ·  release within 6s"
		elseif context.Input.IsKeeperInOwnBox() and not hasBall then
			keeperHint = "GOALKEEPER  ·  tackle button = dive  ·  you catch with your hands in the box"
		elseif not hasBall then
			keeperHint = "GOALKEEPER  ·  outside your box you play with your feet"
		end
	end
	refs.KeeperHint.Text = keeperHint

	-- Profile badge.
	local status = localPlayer:GetAttribute("DataStatus")
	if status == "Loading" or status == nil then
		refs.Badge.Text = "Loading profile..."
	else
		refs.Badge.Text = `LV {localPlayer:GetAttribute("Level") or 1}  ·  {localPlayer:GetAttribute("Coins") or 0} coins`
	end
	refs.SaveWarning.Text = if status == "NotSaving" then "Progress not saving this session" else ""

	-- Contextual buttons: dim what you cannot do right now.
	if touchButtons then
		local hasBall = context.Ball.LocalPlayerHasBall()
		touchButtons.Shoot.TextTransparency = if hasBall then 0 else 0.6
		touchButtons.Pass.TextTransparency = if hasBall then 0 else 0.6
		touchButtons.Tackle.TextTransparency = if hasBall then 0.6 else 0
		touchButtons.Tackle.Text = if context.Input.IsKeeperInOwnBox() then "DIVE" else "TACKLE"
		touchButtons.Shoot.Text = if hasBall and context.Ball.IsHandHeld() then "PUNT" else "SHOOT"
		touchButtons.Pass.Text = if hasBall and context.Ball.IsHandHeld() then "THROW" else "PASS"
		touchButtons.Sprint.BackgroundColor3 = if context.Input.IsSprintToggled() then COLORS.Charge else COLORS.Panel
		touchButtons.BallCam.TextTransparency = if context.Camera.IsBallCam() then 0 else 0.4
	end
end

-- Public ----------------------------------------------------------------------------------

function HUDController.GetAbilityButtons()
	return abilityButtons
end

function HUDController.ShowBanner(title: string, subtitle: string, color: Color3, seconds: number)
	showBanner(title, subtitle, color, seconds)
end

-- Adds a line to the match feed under the scoreboard.
function HUDController.AddFeed(text: string, color: Color3)
	addFeed(text, color)
end

-- Brief full-screen colour flash (goals, Awakening).
function HUDController.Flash(color: Color3, seconds: number)
	refs.Flash.BackgroundColor3 = color
	refs.Flash.BackgroundTransparency = 0.55
	TweenService:Create(refs.Flash, TweenInfo.new(seconds), { BackgroundTransparency = 1 }):Play()
end

function HUDController.GetTouchButtons(): { [string]: TextButton }?
	return touchButtons
end

function HUDController.Start(ctx)
	context = ctx
	build()
	MatchRemote.OnClientEvent:Connect(onMatchEvent)
	BallRemote.OnClientEvent:Connect(function(kind: string, action: any, userId: any, data: any)
		if kind ~= "Action" or type(data) ~= "table" then
			return
		end
		if action == "Tackle" and data.success then
			-- Bot against bot is not news; show a tackle only when a player is involved.
			if data.bot and data.victimBot then
				return
			end
			local winner = if data.bot then "A bot" else displayName(userId)
			local loser = if data.victimBot then "a bot" else displayName(data.victim)
			addFeed(`{winner} won the ball from {loser}`, playerColor(userId))
		elseif action == "Save" and data.bot then
			local team = if type(data.team) == "string" then data.team else ""
			local info = nil
			for _, candidate in GameConfig.Teams do
				if candidate.Name == team then
					info = candidate
				end
			end
			addFeed(`SAVE  {team} keeper`, if info then info.Color.Color else COLORS.Charge)
		elseif action == "Save" then
			addFeed(`SAVE  {displayName(userId)}`, playerColor(userId))
		elseif action == "HoldExpired" and userId == localPlayer.UserId then
			showBanner("TOO SLOW", "A keeper may hold the ball for 6 seconds", COLORS.Overcharge, 1.6)
		end
	end)
	AbilityRemote.OnClientEvent:Connect(function(kind: string, userId: any, ultimateId: any, data: any)
		if kind == "Awakening" then
			local ultimate = AbilityConfig.Ultimates[ultimateId]
			local isBot = type(data) == "table" and type(data.label) == "string"
			local team = if isBot and type(data.team) == "string" then `{data.team} ` else ""
			addFeed(`{if isBot then team .. data.label else displayName(userId)} AWAKENED`, if ultimate then ultimate.Color else COLORS.Ego)
		end
	end)
	RunService.RenderStepped:Connect(update)
end

return HUDController
