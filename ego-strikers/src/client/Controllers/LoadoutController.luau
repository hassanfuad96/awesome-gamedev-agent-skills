-- Loadout menu: choose one ability per slot and an ultimate. Toggle with L (PC), the
-- Back/Select button (gamepad) or the LOADOUT button. Every change is a request; the server
-- validates slot category and the power budget and replies with EquipResult.
--
-- Built from code for the prototype, like the HUD; Phase 5 replaces it with authored UI.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiFx = require(script.Parent.Parent:WaitForChild("Util"):WaitForChild("UiFx"))
local AbilityConfig = require(Shared.Config.AbilityConfig)
local ProgressionConfig = require(Shared.Config.ProgressionConfig)
local Loadout = require(Shared.Util.Loadout)
local Progression = require(Shared.Util.Progression)

local HttpService = game:GetService("HttpService")

local AbilityRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("AbilityRemote")

local localPlayer = Players.LocalPlayer

local PANEL = Color3.fromRGB(10, 12, 18)
local WHITE = Color3.fromRGB(240, 244, 255)
local MUTED = Color3.fromRGB(120, 130, 150)
local GOLD = Color3.fromRGB(255, 200, 40)
local ERROR = Color3.fromRGB(255, 90, 80)
local FONT = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamBold

local LoadoutController = {}

local sounds: any = nil -- SoundController, set in Start

local gui: ScreenGui
local panel: Frame
local powerLabel: TextLabel
local descriptionLabel: TextLabel
local messageLabel: TextLabel
-- optionButtons[slot][id] = button (slot ULTIMATE_SLOT for ultimates)
local optionButtons: { [number]: { [string]: TextButton } } = {}

local function currentSlots(): { string }
	local slots = {}
	for slot = 1, Loadout.SLOT_COUNT do
		slots[slot] = localPlayer:GetAttribute(`Slot{slot}`) or ""
	end
	return slots
end

-- Display only: the server checks unlocks again on every equip.
local function purchased(): { [string]: boolean }
	local raw = localPlayer:GetAttribute("Purchased")
	if type(raw) ~= "string" then
		return {}
	end
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	return if ok and type(decoded) == "table" then decoded else {}
end

local function isUnlocked(id: string, owned: { [string]: boolean }): boolean
	local level = localPlayer:GetAttribute("Level") or 1
	return Progression.isUnlocked(id, level, owned, ProgressionConfig.Unlocks)
end

local function lockNote(id: string): string
	local rule = ProgressionConfig.Unlocks[id]
	if not rule then
		return ""
	end
	return `  Unlocks at level {rule.Level}, or buy it for {rule.Coins} coins in the shop (P).`
end

local function text(parent: Instance, value: string, size: UDim2, font: Enum.Font?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Font = font or FONT_BODY
	l.Text = value
	l.TextColor3 = WHITE
	l.TextScaled = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Parent = parent
	return l
end

local function refresh()
	if not panel then
		return
	end
	local slots = currentSlots()
	local ultimate = localPlayer:GetAttribute("Ultimate")
	local power = Loadout.power(slots)
	powerLabel.Text = `Build power {power} / {AbilityConfig.MaxBuildPower}`
	powerLabel.TextColor3 = if power > AbilityConfig.MaxBuildPower then ERROR else GOLD
	local owned = purchased()

	for slot, buttons in optionButtons do
		for id, button in buttons do
			local selected
			local fits = true
			local color
			if slot == Loadout.ULTIMATE_SLOT then
				selected = ultimate == id
				color = AbilityConfig.Ultimates[id].Color
			else
				selected = slots[slot] == id
				color = AbilityConfig.Abilities[id].Color
				local trial = table.clone(slots)
				trial[slot] = id
				fits = Loadout.validate(trial, ultimate or AbilityConfig.DefaultLoadout.Ultimate)
			end
			local unlocked = isUnlocked(id, owned)
			fits = fits and unlocked
			local rule = ProgressionConfig.Unlocks[id]
			local baseName = button:GetAttribute("BaseText") :: string
			button.Text = if unlocked or not rule then baseName else `LOCKED · LV {rule.Level}`
			local buttonStroke = button:FindFirstChildOfClass("UIStroke") :: UIStroke
			buttonStroke.Color = if selected then color else MUTED
			buttonStroke.Thickness = if selected then 3 else 1
			button.TextColor3 = if fits then WHITE else MUTED
			button.BackgroundTransparency = if selected then 0 else 0.3
		end
	end
end

local function describe(name: string, description: string, extra: string)
	descriptionLabel.Text = `{name}: {description}{extra}`
end

local function optionButton(parent: Instance, labelText: string): TextButton
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(150, 34)
	b.BackgroundColor3 = Color3.fromRGB(24, 28, 40)
	b.Font = FONT_BODY
	b.Text = labelText
	b:SetAttribute("BaseText", labelText)
	b.TextScaled = true
	b.TextColor3 = WHITE
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 8)
	c.Parent = b
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = MUTED
	s.Parent = b
	local p = Instance.new("UIPadding")
	p.PaddingTop = UDim.new(0, 7)
	p.PaddingBottom = UDim.new(0, 7)
	p.PaddingLeft = UDim.new(0, 6)
	p.PaddingRight = UDim.new(0, 6)
	p.Parent = b
	b.Parent = parent
	return b
end

local function row(parent: Instance, order: number, title: string): Frame
	local frame = Instance.new("Frame")
	frame.Name = `Row{order}`
	frame.LayoutOrder = order
	frame.BackgroundTransparency = 1
	frame.Size = UDim2.new(1, 0, 0, 58)
	local heading = text(frame, title, UDim2.new(1, 0, 0, 16))
	heading.TextColor3 = MUTED
	local options = Instance.new("Frame")
	options.Name = "Options"
	options.BackgroundTransparency = 1
	options.Position = UDim2.fromOffset(0, 20)
	options.Size = UDim2.new(1, 0, 0, 34)
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.Parent = options
	options.Parent = frame
	frame.Parent = parent
	return options
end

local function build(parentGui: Instance)
	gui = Instance.new("ScreenGui")
	gui.Name = "LoadoutMenu"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 10
	gui.Enabled = false

	local scale = Instance.new("UIScale")
	scale.Parent = gui

	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(560, 470)
	panel.BackgroundColor3 = PANEL
	panel.BackgroundTransparency = 0.05
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 12)
	c.Parent = panel
	local s = Instance.new("UIStroke")
	s.Color = GOLD
	s.Thickness = 2
	s.Parent = panel
	-- Rows go in Content (with the list layout); the close button sits directly on the panel.
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.fromScale(1, 1)
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 14)
	padding.PaddingLeft = UDim.new(0, 18)
	padding.PaddingRight = UDim.new(0, 18)
	padding.PaddingBottom = UDim.new(0, 14)
	padding.Parent = content
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = content
	content.Parent = panel

	local title = text(content, "BUILD YOUR EGO", UDim2.new(1, -40, 0, 26), FONT)
	title.LayoutOrder = 0

	for slot, slotInfo in AbilityConfig.Slots do
		local options = row(content, slot, `{slot} · {string.upper(slotInfo.Label)}   [{slotInfo.Key}]`)
		optionButtons[slot] = {}
		for _, id in Loadout.optionsFor(slot) do
			local ability = AbilityConfig.Abilities[id]
			local button = optionButton(options, `{ability.Name} ({ability.Power})`)
			optionButtons[slot][id] = button
			button.Activated:Connect(function()
				describe(
					ability.Name,
					ability.Description,
					`  Cooldown {ability.CooldownSeconds}s, stamina {ability.StaminaCost}.`
				)
				messageLabel.Text = ""
				if not isUnlocked(id, purchased()) then
					describe(ability.Name, ability.Description, lockNote(id))
					return
				end
				AbilityRemote:FireServer("Equip", slot, id)
			end)
		end
	end

	local ultimateOptions = row(content, 5, `ULTIMATE (EGO AWAKENING)   [{AbilityConfig.UltimateKey}]`)
	optionButtons[Loadout.ULTIMATE_SLOT] = {}
	for _, id in Loadout.ultimateOptions() do
		local ultimate = AbilityConfig.Ultimates[id]
		local button = optionButton(ultimateOptions, ultimate.Name)
		optionButtons[Loadout.ULTIMATE_SLOT][id] = button
		button.Activated:Connect(function()
			describe(ultimate.Name, ultimate.Description, `  Lasts {AbilityConfig.Ego.AwakeningSeconds}s.`)
			messageLabel.Text = ""
			if not isUnlocked(id, purchased()) then
				describe(ultimate.Name, ultimate.Description, lockNote(id))
				return
			end
			AbilityRemote:FireServer("Equip", Loadout.ULTIMATE_SLOT, id)
		end)
	end

	powerLabel = text(content, "", UDim2.new(1, 0, 0, 18))
	powerLabel.LayoutOrder = 6
	descriptionLabel = text(content, "Pick an ability to see what it does.", UDim2.new(1, 0, 0, 36))
	descriptionLabel.LayoutOrder = 7
	descriptionLabel.TextWrapped = true
	descriptionLabel.TextColor3 = MUTED
	messageLabel = text(content, "", UDim2.new(1, 0, 0, 16))
	messageLabel.LayoutOrder = 8

	local close = Instance.new("TextButton")
	close.Name = "Close"
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -10, 0, 10)
	close.Size = UDim2.fromOffset(34, 34)
	close.BackgroundTransparency = 1
	close.Font = FONT
	close.Text = "X"
	close.TextScaled = true
	close.TextColor3 = WHITE
	close.ZIndex = 2
	close.Parent = panel
	close.Activated:Connect(function()
		LoadoutController.SetOpen(false)
	end)

	panel.Parent = gui
	gui.Parent = parentGui
	UiFx.bindButtons(gui)

	-- Scale with the screen like the HUD.
	local camera = game:GetService("Workspace").CurrentCamera
	local function rescale()
		local viewport = camera.ViewportSize
		scale.Scale = math.clamp(math.min(viewport.X / 600, viewport.Y / 520), 0.55, 1.2)
	end
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	rescale()
end

function LoadoutController.SetOpen(open: boolean)
	if sounds and open ~= gui.Enabled then
		sounds.Play(if open then "UiOpen" else "UiClose")
	end
	gui.Enabled = open
	if open then
		refresh()
	end
end

function LoadoutController.Toggle()
	LoadoutController.SetOpen(not gui.Enabled)
end

function LoadoutController.Start(ctx)
	sounds = ctx.Sound
	build(localPlayer:WaitForChild("PlayerGui"))

	ContextActionService:BindAction("ES_Loadout", function(_name, state)
		if state == Enum.UserInputState.Begin then
			LoadoutController.Toggle()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.L, Enum.KeyCode.ButtonSelect)
	ctx.HUD.GetAbilityButtons().Loadout.Activated:Connect(LoadoutController.Toggle)

	AbilityRemote.OnClientEvent:Connect(function(kind: string, ok: any, reason: any)
		if kind ~= "EquipResult" then
			return
		end
		if ok then
			messageLabel.Text = "Equipped."
			messageLabel.TextColor3 = GOLD
		else
			messageLabel.Text = if type(reason) == "string" then reason else "Could not equip that."
			messageLabel.TextColor3 = ERROR
		end
		refresh()
	end)

	localPlayer.AttributeChanged:Connect(function(name)
		if string.match(name, "^Slot%d$") or name == "Ultimate" or name == "Level" or name == "Purchased" then
			refresh()
		end
	end)
end

return LoadoutController
