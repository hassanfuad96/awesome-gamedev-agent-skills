-- Shared feel for code-built menus: every button gets a press "pop" and a click sound, and
-- panels scale in when they open. Controllers call UiFx.bindButtons(gui) once after building.

local TweenService = game:GetService("TweenService")

local UiFx = {}

local clickHandler: (() -> ())? = nil

-- SoundController registers the click sound here, so this module needs no controller.
function UiFx.setClickHandler(handler: () -> ())
	clickHandler = handler
end

function UiFx.bindButton(button: GuiButton)
	if button:GetAttribute("UiFxBound") then
		return
	end
	button:SetAttribute("UiFxBound", true)
	local scale = Instance.new("UIScale")
	scale.Name = "PressScale"
	scale.Parent = button
	local info = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	button.MouseButton1Down:Connect(function()
		TweenService:Create(scale, info, { Scale = 0.93 }):Play()
	end)
	local function up()
		TweenService:Create(scale, info, { Scale = 1 }):Play()
	end
	button.MouseButton1Up:Connect(up)
	button.MouseLeave:Connect(up)
	button.Activated:Connect(function()
		up()
		if clickHandler then
			clickHandler()
		end
	end)
end

-- Binds every button under root, including ones added later.
function UiFx.bindButtons(root: Instance)
	for _, descendant in root:GetDescendants() do
		if descendant:IsA("GuiButton") then
			UiFx.bindButton(descendant)
		end
	end
	root.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("GuiButton") then
			UiFx.bindButton(descendant)
		end
	end)
end

-- Scale a panel in from slightly small. baseScale: the UIScale's resting value.
function UiFx.popIn(scale: UIScale, baseScale: number, seconds: number?)
	scale.Scale = baseScale * 0.85
	TweenService:Create(
		scale,
		TweenInfo.new(seconds or 0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = baseScale }
	):Play()
end

-- One-shot pulse: jump to `peak` and settle back to 1.
function UiFx.pulse(scale: UIScale, peak: number, seconds: number?)
	scale.Scale = peak
	TweenService:Create(
		scale,
		TweenInfo.new(seconds or 0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Scale = 1 }
	):Play()
end

return UiFx
