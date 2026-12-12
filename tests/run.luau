-- lune run tests/run
local process = require("@lune/process")

local results = { passed = 0, failed = 0 }
local current = ""

local T = {}

function T.describe(name: string, fn: () -> ())
	current = name
	fn()
end

function T.it(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		results.passed += 1
	else
		results.failed += 1
		print(("FAIL  %s > %s\n      %s"):format(current, name, tostring(err)))
	end
end

local function show(v: any): string
	if type(v) == "string" then
		return string.format("%q", v)
	end
	return tostring(v)
end

function T.eq(actual: any, expected: any)
	if actual ~= expected then
		error(("expected %s, got %s"):format(show(expected), show(actual)), 2)
	end
end

function T.truthy(v: any, msg: string?)
	if not v then
		error(msg or "expected a truthy value", 2)
	end
end

local specs = {
	require("./translator.spec"),
	require("./extract.spec"),
	require("./tools.spec"),
}
for _, spec in specs do
	spec(T)
end

print(("%d passed, %d failed"):format(results.passed, results.failed))
if results.failed > 0 then
	process.exit(1)
end
