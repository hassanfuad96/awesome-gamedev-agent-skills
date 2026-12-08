-- Runs the unit tests in Specs when the server starts in Studio (never on live servers).
-- Results go to the Output window: one line per failure, then a summary.
-- Turn it off with DebugConfig.RunTestsInStudio.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local DebugConfig = require(ReplicatedStorage:WaitForChild("Shared").Config.DebugConfig)

if not RunService:IsStudio() or not DebugConfig.RunTestsInStudio then
	return
end

local TestKit = require(script.Parent.TestKit)
TestKit.report(TestKit.run(script.Parent.Specs))
