-- Lobby queue UI: FIND MATCH (M), the searching timer, MATCH FOUND, and REJOIN / ABANDON for
-- a match the player dropped out of. Only shown on lobby servers.
--
-- The client only sends requests ("Queue", "Cancel", "Rejoin", "Abandon"). What it shows comes
-- from the server: the player's "QueueState" and "QueuedAt" attributes, and "ServerRole" and
-- "QueueSize" on ReplicatedStorage.MatchState.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MatchmakingConfig = require(Shared.Config.MatchmakingConfig)
local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))

local MatchmakingRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("MatchmakingRemote")
local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local localPlayer = Players.LocalPlayer

local PANEL = Color3.fromRGB(10, 12, 18)
local WHITE = Color3.fromRGB(240, 244, 255)
local MUTED = Color3.fromRGB(120, 130, 150)
local GOLD = Color3.fromRGB(255, 200, 40)
local GOOD = Color3.fromRGB(120, 255, 90)
local ERROR = Color3.fromRGB(255, 90, 80)
local FONT = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamBold
local MESSAGE_SECONDS = 6

local MatchmakingController = {}

local context
local gui: ScreenGui
local scale: UIScale
local mainButton: TextButton
local mainStroke: UIStroke
local secondaryButton: TextButton
local statusLabel: TextLabel
local message = ""
local messageUntil = 0
local lastState = ""

local function state(): string
	local value = localPlayer:GetAttribute("QueueState")
	return if type(value) == "string" then value else "Idle"
end

local function formatTime(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function primaryAction()
	local current = state()
	if current == "Idle" then
		MatchmakingRemote:FireServer("Queue")
	elseif current == "Rejoin" then
		MatchmakingRemote:FireServer("Rejoin")
	end
end

local function secondaryAction()
	local current = state()
	if current == "Queued" then
		MatchmakingRemote:FireServer("Cancel")
	elseif current == "Rejoin" then
		MatchmakingRemote:FireServer("Abandon")
	end
end

local function button(name: string, position: UDim2, size: UDim2, font: Enum.Font): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Position = position
	b.Size = size
	b.BackgroundColor3 = PANEL
	b.BackgroundTransparency = 0.1
	b.Font = font
	b.Text = ""
	b.TextColor3 = WHITE
	b.TextScaled = true
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 8)
	c.Parent = b
	local p = Instance.new("UIPadding")
	p.PaddingTop = UDim.new(0.2, 0)
	p.PaddingBottom = UDim.new(0.2, 0)
	p.PaddingLeft = UDim.new(0, 8)
	p.PaddingRight = UDim.new(0, 8)
	p.Parent = b
	b.Parent = gui
	return b
end

local function build(playerGui: Instance)
	gui = Instance.new("ScreenGui")
	gui.Name = "Matchmaking"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 1
	gui.Enabled = false
	scale = Instance.new("UIScale")
	scale.Parent = gui

	-- Left edge, under the HUD's LOADOUT / PROFILE / SETTINGS buttons.
	mainButton = button("FindMatch", UDim2.fromOffset(12, 232), UDim2.fromOffset(200, 46), FONT)
	mainStroke = Instance.new("UIStroke")
	mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	mainStroke.Thickness = 3
	mainStroke.Color = GOLD
	mainStroke.Parent = mainButton

	statusLabel = Instance.new("TextLabel")
	statusLabel.Name = "Status"
	statusLabel.BackgroundTransparency = 1
	statusLabel.Position = UDim2.fromOffset(12, 282)
	statusLabel.Size = UDim2.fromOffset(300, 16)
	statusLabel.Font = FONT_BODY
	statusLabel.TextScaled = true
	statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	statusLabel.TextColor3 = MUTED
	statusLabel.TextStrokeTransparency = 0.5
	statusLabel.Text = ""
	statusLabel.Parent = gui

	secondaryButton = button("Secondary", UDim2.fromOffset(12, 304), UDim2.fromOffset(120, 30), FONT_BODY)
	secondaryButton.TextColor3 = MUTED

	gui.Parent = playerGui
	UiFx.bindButtons(gui)
	mainButton.Activated:Connect(primaryAction)
	secondaryButton.Activated:Connect(secondaryAction)
end

local function update()
	local role = MatchState:GetAttribute("ServerRole")
	gui.Enabled = role == "Lobby"
	if not gui.Enabled then
		return
	end
	-- Same scale as the HUD, so this lines up with its buttons.
	local viewport = Workspace.CurrentCamera.ViewportSize
	scale.Scale = math.clamp(math.min(viewport.X, viewport.Y) / 720, 0.65, 1.3)

	local current = state()
	local queueSize = MatchState:GetAttribute("QueueSize") or 0
	local keyHint = if UserInputService.KeyboardEnabled then " (M)" else ""
	local status = ""

	if current == "Queued" then
		local since = localPlayer:GetAttribute("QueuedAt") or Workspace:GetServerTimeNow()
		local waited = Workspace:GetServerTimeNow() - since
		mainButton.Text = `SEARCHING  {formatTime(waited)}`
		mainStroke.Color = GOLD:Lerp(WHITE, 0.5 + 0.5 * math.sin(os.clock() * 5))
		secondaryButton.Text = "CANCEL"
		secondaryButton.Visible = true
		status = if waited < MatchmakingConfig.RelaxAfterSeconds
			then `{queueSize} in queue  ·  needs {MatchmakingConfig.FullSize}, or fewer after {MatchmakingConfig.RelaxAfterSeconds}s`
			else `{queueSize} in queue  ·  starting with whoever is ready`
	elseif current == "Found" then
		mainButton.Text = "MATCH FOUND"
		mainStroke.Color = GOOD
		secondaryButton.Visible = false
		status = "Joining the match..."
	elseif current == "Rejoin" then
		mainButton.Text = `REJOIN MATCH{keyHint}`
		mainStroke.Color = GOOD
		secondaryButton.Text = "ABANDON"
		secondaryButton.Visible = true
		status = "You left a match that is still being played"
	else
		mainButton.Text = `FIND MATCH{keyHint}`
		mainStroke.Color = GOLD
		secondaryButton.Visible = false
		status = if queueSize > 0 then `{queueSize} in queue` else "Practise here while you wait"
	end

	if os.clock() < messageUntil then
		statusLabel.Text = message
		statusLabel.TextColor3 = ERROR
	else
		statusLabel.Text = status
		statusLabel.TextColor3 = MUTED
	end

	if current ~= lastState then
		if current == "Found" then
			context.HUD.ShowBanner("MATCH FOUND", "Joining...", GOOD, 4)
			context.Sound.Play("Kickoff")
		end
		lastState = current
	end
end

function MatchmakingController.Start(ctx)
	context = ctx
	build(localPlayer:WaitForChild("PlayerGui"))

	MatchmakingRemote.OnClientEvent:Connect(function(kind: string, text: any)
		if kind == "Status" and type(text) == "string" then
			message = text
			messageUntil = os.clock() + MESSAGE_SECONDS
			context.Sound.Play("UiError")
		end
	end)

	ContextActionService:BindAction("ES_FindMatch", function(_name, inputState)
		if inputState == Enum.UserInputState.Begin and gui.Enabled then
			if state() == "Queued" then
				secondaryAction()
			else
				primaryAction()
			end
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.M)

	RunService.RenderStepped:Connect(update)
end

return MatchmakingController
