-- Settings menu (O, or the SETTINGS button): volume sliders, camera shake and reduced effects,
-- and the vote for how good the bots are (one vote per player; the server counts them).
-- Values live in the player's saved profile. The server publishes them as the JSON attribute
-- "Settings"; a change is applied locally at once and sent to the server to be saved.

local ContextActionService = game:GetService("ContextActionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local BOT_DIFFICULTY = require(Shared.Config.BalanceConfig).BotDifficulty
local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))

local ProfileRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ProfileRemote")
local MatchRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")
local DIFFICULTY_HEIGHT = if BOT_DIFFICULTY.Choice.Enabled then 96 else 0

local localPlayer = Players.LocalPlayer

local PANEL = Color3.fromRGB(10, 12, 18)
local WHITE = Color3.fromRGB(240, 244, 255)
local MUTED = Color3.fromRGB(120, 130, 150)
local ACCENT = Color3.fromRGB(0, 140, 255)
local FONT = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamBold
local LEVEL_MAX = 10

local SettingsController = {}

local sounds: any = nil -- SoundController, set in Start

local values: { [string]: any } = {}
local listeners: { (string, any) -> () } = {}
local gui: ScreenGui
local scale: UIScale
local baseScale = 1
local rows: { [string]: { update: () -> () } } = {}

for key, default in ProgressionConfig.DefaultProfile.settings do
	values[key] = default
end

function SettingsController.Get(key: string): any
	return values[key]
end

-- Volume settings as 0..1.
function SettingsController.GetVolume(key: string): number
	local value = values[key]
	return if type(value) == "number" then math.clamp(value / LEVEL_MAX, 0, 1) else 1
end

-- callback(key, value) runs on every change, and once per key when first connected.
function SettingsController.OnChanged(callback: (string, any) -> ())
	table.insert(listeners, callback)
	for key, value in values do
		callback(key, value)
	end
end

local function apply(key: string, value: any)
	if values[key] == value then
		return
	end
	values[key] = value
	for _, callback in listeners do
		callback(key, value)
	end
	local row = rows[key]
	if row then
		row.update()
	end
end

local function set(key: string, value: any)
	apply(key, value)
	ProfileRemote:FireServer("SetSetting", key, value)
end

local function readAttribute()
	local raw = localPlayer:GetAttribute("Settings")
	if type(raw) ~= "string" then
		return
	end
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or type(decoded) ~= "table" then
		return
	end
	for key, spec in ProgressionConfig.Settings do
		local value = decoded[key]
		local expected = if spec.Type == "level" then "number" else "boolean"
		if type(value) == expected then
			apply(key, value)
		end
	end
end

local function label(parent: Instance, text: string, size: UDim2, position: UDim2, font: Enum.Font?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position
	l.Font = font or FONT_BODY
	l.Text = text
	l.TextColor3 = WHITE
	l.TextScaled = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Parent = parent
	return l
end

local function button(parent: Instance, text: string, size: UDim2, position: UDim2): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = Color3.fromRGB(24, 28, 40)
	b.Font = FONT
	b.Text = text
	b.TextColor3 = WHITE
	b.TextScaled = true
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 8)
	c.Parent = b
	b.Parent = parent
	return b
end

-- Bot difficulty: one button per level. Each shows how many players voted for it; yours is
-- highlighted, and pressing it again withdraws the vote. The line below says what the
-- bots are on now and what the vote will change it to.
local function buildDifficulty(panel: Frame, y: number)
	label(panel, "Bot difficulty", UDim2.fromOffset(200, 20), UDim2.fromOffset(18, y + 8))
	local status = label(panel, "", UDim2.fromOffset(424, 16), UDim2.fromOffset(18, y + 72))
	status.TextColor3 = MUTED

	local levels = BOT_DIFFICULTY.Order
	local width = math.floor((424 - (#levels - 1) * 6) / #levels)
	local buttons: { [string]: TextButton } = {}
	for index, name in levels do
		local b = button(panel, string.upper(name), UDim2.fromOffset(width, 34), UDim2.fromOffset(18 + (index - 1) * (width + 6), y + 34))
		buttons[name] = b
		b.Activated:Connect(function()
			local mine = localPlayer:GetAttribute("BotDifficultyVote")
			MatchRemote:FireServer("VoteBotDifficulty", if mine == name then "" else name)
		end)
	end

	local function refresh()
		local counts: { [string]: number } = {}
		for _, player in Players:GetPlayers() do
			local vote = player:GetAttribute("BotDifficultyVote")
			if type(vote) == "string" and vote ~= "" then
				counts[vote] = (counts[vote] or 0) + 1
			end
		end
		local mine = localPlayer:GetAttribute("BotDifficultyVote")
		local current = MatchState:GetAttribute("BotDifficulty")
		local pending = MatchState:GetAttribute("BotDifficultyNext")
		for name, b in buttons do
			local count = counts[name] or 0
			b.Text = if count > 0 then `{string.upper(name)}  {count}` else string.upper(name)
			b.BackgroundColor3 = if mine == name then ACCENT else Color3.fromRGB(24, 28, 40)
			b.TextColor3 = if mine == name or current == name then WHITE else MUTED
		end
		local text = `Bots are on {tostring(current or "-")}.`
		if type(pending) == "string" and pending ~= "" then
			text ..= `  {pending} from the next match.`
		elseif MatchState:GetAttribute("ServerRole") == "Lobby" then
			text = "No bots in the lobby. Your vote counts once you are in a match."
		else
			text ..= "  One vote each; most votes wins."
		end
		status.Text = text
	end

	refresh()
	MatchState:GetAttributeChangedSignal("BotDifficulty"):Connect(refresh)
	MatchState:GetAttributeChangedSignal("BotDifficultyNext"):Connect(refresh)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("BotDifficultyVote"):Connect(refresh)
		refresh()
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function()
		task.defer(refresh)
	end)
end

local function build(playerGui: Instance)
	gui = Instance.new("ScreenGui")
	gui.Name = "SettingsMenu"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 11
	gui.Enabled = false
	scale = Instance.new("UIScale")
	scale.Parent = gui

	local ordered = {}
	for key, spec in ProgressionConfig.Settings do
		table.insert(ordered, { key = key, spec = spec })
	end
	table.sort(ordered, function(a, b)
		return a.spec.Order < b.spec.Order
	end)

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(460, 70 + #ordered * 48 + DIFFICULTY_HEIGHT)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.05
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 12)
	c.Parent = panel
	local s = Instance.new("UIStroke")
	s.Color = ACCENT
	s.Thickness = 2
	s.Parent = panel

	label(panel, "SETTINGS", UDim2.fromOffset(300, 26), UDim2.fromOffset(18, 14), FONT)
	local close = button(panel, "X", UDim2.fromOffset(34, 34), UDim2.new(1, -44, 0, 10))
	close.BackgroundTransparency = 1
	close.Activated:Connect(function()
		SettingsController.SetOpen(false)
	end)

	for index, entry in ordered do
		local key, spec = entry.key, entry.spec
		local y = 56 + (index - 1) * 48
		label(panel, spec.Label, UDim2.fromOffset(200, 20), UDim2.fromOffset(18, y + 8))
		if spec.Type == "level" then
			local minus = button(panel, "-", UDim2.fromOffset(36, 36), UDim2.fromOffset(230, y))
			local plus = button(panel, "+", UDim2.fromOffset(36, 36), UDim2.fromOffset(406, y))
			local back = Instance.new("Frame")
			back.Position = UDim2.fromOffset(274, y + 12)
			back.Size = UDim2.fromOffset(124, 12)
			back.BackgroundColor3 = Color3.fromRGB(24, 28, 40)
			back.BorderSizePixel = 0
			local fill = Instance.new("Frame")
			fill.BackgroundColor3 = ACCENT
			fill.BorderSizePixel = 0
			fill.Parent = back
			back.Parent = panel
			rows[key] = {
				update = function()
					fill.Size = UDim2.fromScale(SettingsController.GetVolume(key), 1)
				end,
			}
			minus.Activated:Connect(function()
				set(key, math.max(0, values[key] - 1))
			end)
			plus.Activated:Connect(function()
				set(key, math.min(LEVEL_MAX, values[key] + 1))
			end)
		else
			local toggle = button(panel, "", UDim2.fromOffset(92, 36), UDim2.fromOffset(350, y))
			rows[key] = {
				update = function()
					toggle.Text = if values[key] then "ON" else "OFF"
					toggle.TextColor3 = if values[key] then WHITE else MUTED
					toggle.BackgroundColor3 = if values[key] then ACCENT else Color3.fromRGB(24, 28, 40)
				end,
			}
			toggle.Activated:Connect(function()
				set(key, not values[key])
			end)
		end
		rows[key].update()
	end

	if BOT_DIFFICULTY.Choice.Enabled then
		buildDifficulty(panel, 56 + #ordered * 48)
	end

	panel.Parent = gui
	gui.Parent = playerGui
	UiFx.bindButtons(gui)

	local camera = Workspace.CurrentCamera
	local function rescale()
		local viewport = camera.ViewportSize
		baseScale = math.clamp(math.min(viewport.X / 520, viewport.Y / (400 + DIFFICULTY_HEIGHT)), 0.55, 1.2)
		scale.Scale = baseScale
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	rescale()
end

function SettingsController.SetOpen(open: boolean)
	if open ~= gui.Enabled then
		sounds.Play(if open then "UiOpen" else "UiClose")
	end
	if open and not gui.Enabled then
		UiFx.popIn(scale, baseScale)
	end
	gui.Enabled = open
end

function SettingsController.Toggle()
	SettingsController.SetOpen(not gui.Enabled)
end

-- Reads saved values. Called before the other controllers start, so they see real settings.
function SettingsController.Init()
	readAttribute()
	localPlayer:GetAttributeChangedSignal("Settings"):Connect(readAttribute)
end

function SettingsController.Start(ctx)
	sounds = ctx.Sound
	build(localPlayer:WaitForChild("PlayerGui"))
	ContextActionService:BindAction("ES_Settings", function(_name, state)
		if state == Enum.UserInputState.Begin then
			SettingsController.Toggle()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.O)
	ctx.HUD.GetAbilityButtons().Settings.Activated:Connect(SettingsController.Toggle)
end

return SettingsController
