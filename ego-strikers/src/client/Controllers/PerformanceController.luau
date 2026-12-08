-- Client performance: a frame-rate monitor, automatic effect reduction on slow devices, and a
-- stats overlay (K) for testing.
--
-- When the frame rate stays low, IsLow() turns true and VfxController treats that like the
-- "Reduced effects" setting. It turns off again once the frame rate has recovered for a while.
-- The setting itself is never changed.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PerformanceConfig = require(Shared.Config.PerformanceConfig)

local MatchState = ReplicatedStorage:WaitForChild("MatchState")

local CONFIG = PerformanceConfig.Client
local localPlayer = Players.LocalPlayer

local PerformanceController = {}

local context
local fps = 60
local low = false
local lowFor = 0
local highFor = 0
local overlay: TextLabel
local sinceOverlayUpdate = 0

function PerformanceController.GetFps(): number
	return fps
end

-- True while effects should be reduced because the device is struggling.
function PerformanceController.IsLow(): boolean
	return low
end

local function buildOverlay()
	local gui = Instance.new("ScreenGui")
	gui.Name = "StatsOverlay"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 30
	gui.Enabled = false
	overlay = Instance.new("TextLabel")
	overlay.AnchorPoint = Vector2.new(1, 1)
	overlay.Position = UDim2.new(1, -8, 1, -8)
	overlay.Size = UDim2.fromOffset(230, 92)
	overlay.BackgroundColor3 = Color3.fromRGB(10, 12, 18)
	overlay.BackgroundTransparency = 0.3
	overlay.BorderSizePixel = 0
	overlay.Font = Enum.Font.Code
	overlay.TextSize = 14
	overlay.TextColor3 = Color3.fromRGB(240, 244, 255)
	overlay.TextXAlignment = Enum.TextXAlignment.Left
	overlay.TextYAlignment = Enum.TextYAlignment.Top
	overlay.Text = ""
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingTop = UDim.new(0, 6)
	padding.Parent = overlay
	overlay.Parent = gui
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	return gui
end

local function updateOverlay()
	local ping = 0
	local ok, value = pcall(function()
		return localPlayer:GetNetworkPing()
	end)
	if ok and type(value) == "number" then
		ping = value * 1000
	end
	local serverMs = MatchState:GetAttribute("ServerStepMs")
	overlay.Text = string.format(
		"FPS          %d%s\nPing         %d ms\nServer step  %s ms\nEffects      %d active\nPhase        %s\nBots         %s",
		math.floor(fps + 0.5),
		if low then "  (reduced)" else "",
		math.floor(ping + 0.5),
		if type(serverMs) == "number" then string.format("%.2f", serverMs) else "-",
		context.Vfx.GetActiveCount(),
		tostring(MatchState:GetAttribute("Phase") or "-"),
		tostring(MatchState:GetAttribute("BotDifficulty") or "-")
	)
end

function PerformanceController.Start(ctx)
	context = ctx
	local gui = buildOverlay()

	RunService.RenderStepped:Connect(function(dt: number)
		if dt <= 0 then
			return
		end
		-- Smoothed over roughly half a second.
		fps += (1 / dt - fps) * math.clamp(dt * 2, 0, 1)

		if fps < CONFIG.LowFps then
			lowFor += dt
			highFor = 0
		elseif fps > CONFIG.HighFps then
			highFor += dt
			lowFor = 0
		else
			lowFor = 0
			highFor = 0
		end
		if not low and lowFor >= CONFIG.LowSeconds then
			low = true
		elseif low and highFor >= CONFIG.HighSeconds then
			low = false
		end

		if gui.Enabled then
			sinceOverlayUpdate += dt
			if sinceOverlayUpdate >= 0.25 then
				sinceOverlayUpdate = 0
				updateOverlay()
			end
		end
	end)

	ContextActionService:BindAction("ES_Stats", function(_name, state)
		if state == Enum.UserInputState.Begin then
			gui.Enabled = not gui.Enabled
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.K)
end

return PerformanceController
