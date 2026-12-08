-- A very small test runner, so the project needs no external test framework.
--
-- A spec is a ModuleScript that returns function(t). Inside it:
--   t.test("name", function() ... end)     one test case
--   t.equal(actual, expected, label?)      exact equality
--   t.near(actual, expected, epsilon?, label?)   numbers within epsilon (default 1e-4)
--   t.nearVector(actual, expected, epsilon?, label?)
--   t.truthy(value, label?) / t.falsy(value, label?)
-- A failed check raises an error, which fails that test only.

local TestKit = {}

export type Result = { spec: string, name: string, ok: boolean, message: string? }

local function describe(label: string?): string
	return if label then ` ({label})` else ""
end

local checks = {}

function checks.equal(actual: any, expected: any, label: string?)
	if actual ~= expected then
		error(`expected {tostring(expected)}, got {tostring(actual)}{describe(label)}`, 2)
	end
end

function checks.near(actual: number, expected: number, epsilon: number?, label: string?)
	if type(actual) ~= "number" or math.abs(actual - expected) > (epsilon or 1e-4) then
		error(`expected about {tostring(expected)}, got {tostring(actual)}{describe(label)}`, 2)
	end
end

function checks.nearVector(actual: Vector3, expected: Vector3, epsilon: number?, label: string?)
	if typeof(actual) ~= "Vector3" or (actual - expected).Magnitude > (epsilon or 1e-3) then
		error(`expected about ({tostring(expected)}), got ({tostring(actual)}){describe(label)}`, 2)
	end
end

function checks.truthy(value: any, label: string?)
	if not value then
		error(`expected a truthy value, got {tostring(value)}{describe(label)}`, 2)
	end
end

function checks.falsy(value: any, label: string?)
	if value then
		error(`expected false or nil, got {tostring(value)}{describe(label)}`, 2)
	end
end

-- Runs every spec module in `folder`. Returns the results in run order.
function TestKit.run(folder: Instance): { Result }
	local results: { Result } = {}
	local modules = {}
	for _, child in folder:GetChildren() do
		if child:IsA("ModuleScript") then
			table.insert(modules, child)
		end
	end
	table.sort(modules, function(a, b)
		return a.Name < b.Name
	end)

	for _, module in modules do
		local t = table.clone(checks) :: any
		function t.test(name: string, body: () -> ())
			local ok, message = pcall(body)
			table.insert(results, {
				spec = module.Name,
				name = name,
				ok = ok,
				message = if ok then nil else tostring(message),
			})
		end
		local loaded, spec = pcall(require, module)
		if loaded and type(spec) == "function" then
			local ran, message = pcall(spec, t)
			if not ran then
				table.insert(results, { spec = module.Name, name = "(spec body)", ok = false, message = tostring(message) })
			end
		else
			table.insert(results, {
				spec = module.Name,
				name = "(load)",
				ok = false,
				message = if loaded then "spec must return a function" else tostring(spec),
			})
		end
	end
	return results
end

-- Prints a summary to Output. Returns the number of failed tests.
function TestKit.report(results: { Result }): number
	local failed = 0
	for _, result in results do
		if not result.ok then
			failed += 1
			warn(`[Tests] FAIL  {result.spec} > {result.name}: {result.message}`)
		end
	end
	local summary = `[Tests] {#results - failed} passed, {failed} failed, {#results} total`
	if failed > 0 then
		warn(summary)
	else
		print(summary)
	end
	return failed
end

return TestKit
