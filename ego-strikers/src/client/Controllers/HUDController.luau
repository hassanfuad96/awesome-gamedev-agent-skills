-- In-match HUD: score and timer (top), banners (centre), stamina / charge / EGO (bottom),
-- touch buttons (bottom right, touch devices only) and key hints (keyboard only).
--
-- Built from code for the prototype; move it to an authored ScreenGui in StarterGui during
-- the Phase 5 UI pass and keep the same element names so this controller still binds.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityConfig = require(Shared.Config.AbilityConfig)
local GameConfig = require(Shared.Config.GameConfig)
local BalanceConfig = require(Shared.Config.BalanceConfig)

local MatchRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchRemote")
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
}
local bannerUntil = 0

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

	-- Scoreboard
	local board = Instance.new("Frame")
	board.Name = "Scoreboard"
	board.AnchorPoint = Vector2.new(0.5, 0)
	board.Position = UDim2.new(0.5, 0, 0, 8)
	board.Size = UDim2.fromOffset(320, 66)
	board.BackgroundColor3 = COLORS.Panel
	board.BackgroundTransparency = 0.15
	corner(board, 10)
	stroke(board, COLORS.Blue, 2)
	refs.BlueName = label(board, "BlueName", "BLUE", UDim2.fromOffset(80, 22), UDim2.fromOffset(10, 8), FONT)
	refs.BlueName.TextColor3 = COLORS.Blue
	refs.RedName = label(board, "RedName", "RED", UDim2.fromOffset(80, 22), UDim2.fromOffset(230, 8), FONT)
	refs.RedName.TextColor3 = COLORS.Red
	refs.Score = label(board, "Score", "0 - 0", UDim2.fromOffset(120, 34), UDim2.fromOffset(100, 4), FONT)
	refs.Timer = label(board, "Timer", "5:00", UDim2.fromOffset(120, 20), UDim2.fromOffset(100, 40))
	refs.Phase = label(board, "Phase", "", UDim2.fromOffset(80, 16), UDim2.fromOffset(10, 40))
	refs.Phase.TextColor3 = COLORS.Muted
	refs.TeamTag = label(board, "TeamTag", "", UDim2.fromOffset(80, 16), UDim2.fromOffset(230, 40))
	board.Parent = gui

	-- Centre banner
	local banner = Instance.new("Frame")
	banner.Name = "Banner"
	banner.AnchorPoint = Vector2.new(0.5, 0.5)
	banner.Position = UDim2.fromScale(0.5, 0.32)
	banner.Size = UDim2.fromOffset(520, 130)
	banner.BackgroundTransparency = 1
	banner.Visible = false
	refs.BannerTitle = label(banner, "Title", "", UDim2.new(1, 0, 0, 84), UDim2.fromOffset(0, 0), FONT)
	refs.BannerTitle.TextStrokeTransparency = 0.2
	refs.BannerSub = label(banner, "Subtitle", "", UDim2.new(1, 0, 0, 30), UDim2.fromOffset(0, 90))
	refs.BannerSub.TextStrokeTransparency = 0.4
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
			"Hold LMB/F shoot  ·  E pass  ·  R tackle  ·  Shift sprint  ·  Q Z X V abilities  ·  G Awaken  ·  C ball cam  ·  L loadout  ·  P profile",
			UDim2.fromOffset(860, 18),
			UDim2.new(0, 12, 1, -28)
		)
		hint.TextXAlignment = Enum.TextXAlignment.Left
		hint.TextColor3 = COLORS.Muted
	end

	gui.Parent = localPlayer:WaitForChild("PlayerGui")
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
	refs.Banner.Visible = true
	bannerUntil = os.clock() + seconds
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
			context.Camera.PlayGoalCinematic(data.scoringTeam)
		end
	elseif kind == "MatchEnded" and type(data) == "table" then
		local blue, red = data.Blue or 0, data.Red or 0
		local title = if blue == red then "DRAW" elseif blue > red then "BLUE WINS" else "RED WINS"
		local color = if blue == red then COLORS.White elseif blue > red then COLORS.Blue else COLORS.Red
		showBanner(title, `Full time  {blue} - {red}`, color, GameConfig.ResultsSeconds)
	end
end

local function update()
	local viewport = Workspace.CurrentCamera.ViewportSize
	refs.Scale.Scale = math.clamp(math.min(viewport.X, viewport.Y) / 720, 0.65, 1.3)

	local phase = MatchState:GetAttribute("Phase") or "Waiting"
	local endsAt = MatchState:GetAttribute("PhaseEndsAt") or 0
	local now = Workspace:GetServerTimeNow()

	refs.Score.Text = `{MatchState:GetAttribute("ScoreBlue") or 0} - {MatchState:GetAttribute("ScoreRed") or 0}`
	if phase == "Playing" then
		refs.Timer.Text = formatTime(endsAt - now)
	else
		refs.Timer.Text = formatTime(MatchState:GetAttribute("MatchRemaining") or GameConfig.MatchSeconds)
	end
	refs.Phase.Text = if phase == "Playing" then "" else string.upper(phase)

	local team = localPlayer.Team
	refs.TeamTag.Text = if team then string.upper(team.Name) else "SPECTATOR"
	refs.TeamTag.TextColor3 = if team then team.TeamColor.Color else COLORS.Muted

	-- Countdown banner overrides others.
	if phase == "Countdown" then
		local left = math.ceil(endsAt - now)
		refs.BannerTitle.Text = if left > 0 then tostring(left) else "GO!"
		refs.BannerTitle.TextColor3 = COLORS.White
		refs.BannerSub.Text = "Kickoff"
		refs.Banner.Visible = true
		bannerUntil = os.clock() + 0.6
	elseif os.clock() > bannerUntil then
		refs.Banner.Visible = false
	end

	-- Stamina
	local stamina = localPlayer:GetAttribute("Stamina") or BalanceConfig.Stamina.Max
	refs.StaminaFill.Size = UDim2.fromScale(math.clamp(stamina / BalanceConfig.Stamina.Max, 0, 1), 1)

	-- Charge
	local charge = context.Input.GetChargeAlpha()
	refs.ChargeBack.Visible = charge ~= nil
	if charge then
		refs.ChargeFill.Size = UDim2.fromScale(charge, 1)
		refs.ChargeFill.BackgroundColor3 = if charge > BalanceConfig.Shot.SweetSpotEnd then COLORS.Overcharge else COLORS.Charge
	end

	updateAbilities()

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

function HUDController.GetTouchButtons(): { [string]: TextButton }?
	return touchButtons
end

function HUDController.Start(ctx)
	context = ctx
	build()
	MatchRemote.OnClientEvent:Connect(onMatchEvent)
	RunService.RenderStepped:Connect(update)
end

return HUDController
