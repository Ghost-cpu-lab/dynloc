--[[
	dynloc extract: list the player-facing text of a Roblox place, ready for translators.

	lune run tools/extract -- <place.rbxl|.rbxlx|.rbxm|.rbxmx|folder of .luau> [options]

	Options
		--out <file>        write here (default: print to stdout)
		--json              JSON instead of CSV
		--langs pt,es,ja    add empty language columns to the CSV
		--skip <text>       skip scripts whose full name contains this text (repeatable)
		--include-disabled  also read disabled scripts

	The CSV has the columns Roblox's localization import expects (Key, Source, Context, Example, <languages>).
	Context stays empty on purpose: a Context scopes an entry to one instance and the runtime lines would stop matching.
	Example tells the translator where the line comes from and what kind it is.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local Extract = require("./lib/extract")
local Csv = require("./lib/csv")

local args = process.args
local input: string? = nil
local out: string? = nil
local asJson = false
local langs: { string } = {}
local skips: { string } = {}
local includeDisabled = false

local i = 1
while i <= #args do
	local a = args[i]
	if a == "--out" then
		out = args[i + 1]
		i += 1
	elseif a == "--json" then
		asJson = true
	elseif a == "--langs" then
		langs = string.split(args[i + 1] or "", ",")
		i += 1
	elseif a == "--skip" then
		table.insert(skips, args[i + 1] or "")
		i += 1
	elseif a == "--include-disabled" then
		includeDisabled = true
	elseif a == "--" then
		-- ignore
	elseif not input then
		input = a
	end
	i += 1
end

if not input then
	print("usage: lune run tools/extract -- <place.rbxl | folder> [--out file] [--json] [--langs pt,es]")
	process.exit(1)
end

local found = {}

local function skipped(name: string): boolean
	for _, s in skips do
		if s ~= "" and string.find(name, s, 1, true) then
			return true
		end
	end
	return false
end

local GUI_TEXT = { TextLabel = { "Text" }, TextButton = { "Text" }, TextBox = { "PlaceholderText" } }

local function fromInstances(root)
	for _, inst in root:GetDescendants() do
		local name = inst:GetFullName()
		if skipped(name) then
			continue
		end
		local class = inst.ClassName
		if inst:IsA("LuaSourceContainer") then
			local enabled = true
			pcall(function()
				enabled = not inst.Disabled
			end)
			pcall(function()
				enabled = enabled and inst.Enabled ~= false
			end)
			if enabled or includeDisabled or class == "ModuleScript" then
				local ok, source = pcall(function()
					return inst.Source
				end)
				if ok and type(source) == "string" then
					for _, f in Extract.fromSource(source, name) do
						table.insert(found, f)
					end
				end
			end
		elseif GUI_TEXT[class] then
			local auto = true
			pcall(function()
				auto = inst.AutoLocalize
			end)
			if auto then
				for _, prop in GUI_TEXT[class] do
					local ok, text = pcall(function()
						return inst[prop]
					end)
					if ok and type(text) == "string" and string.find(text, "%a%a") and not string.find(text, "^%s*$") then
						table.insert(found, { source = text, kind = "gui", where = name })
					end
				end
			end
		elseif class == "ProximityPrompt" then
			for _, prop in { "ActionText", "ObjectText" } do
				local text = inst[prop]
				if type(text) == "string" and string.find(text, "%a%a") then
					table.insert(found, { source = text, kind = "gui", where = name })
				end
			end
		end
	end
end

local function fromFolder(dir: string)
	for _, entry in fs.readDir(dir) do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			if entry ~= "node_modules" and entry ~= "Packages" and string.sub(entry, 1, 1) ~= "." then
				fromFolder(path)
			end
		elseif (string.find(entry, "%.luau?$")) and not skipped(path) then
			for _, f in Extract.fromSource(fs.readFile(path), path) do
				table.insert(found, f)
			end
		end
	end
end

local path = input :: string
if fs.isDir(path) then
	fromFolder(path)
else
	local bytes = fs.readFile(path)
	local ext = string.lower(string.match(path, "%.(%w+)$") or "")
	local root
	if ext == "rbxl" or ext == "rbxlx" then
		root = roblox.deserializePlace(bytes)
	else
		local model = roblox.deserializeModel(bytes)
		root = roblox.Instance.new("Folder")
		for _, inst in model do
			inst.Parent = root
		end
	end
	fromInstances(root)
end

local rows = Extract.dedupe(found)
table.sort(rows, function(a, b)
	if a.kind ~= b.kind then
		return a.kind < b.kind
	end
	return a.source < b.source
end)

local text
if asJson then
	text = serde.encode("json", rows, true)
else
	local header = { "Key", "Source", "Context", "Example" }
	for _, l in langs do
		table.insert(header, l)
	end
	local list = { header }
	for _, r in rows do
		local row = { "", r.source, "", ("%s @ %s%s"):format(r.kind, r.where, if r.uses > 1 then (" (+%d more)"):format(r.uses - 1) else "") }
		for _ in langs do
			table.insert(row, "")
		end
		table.insert(list, row)
	end
	text = Csv.encode(list)
end

if out then
	fs.writeFile(out, text)
	print(("dynloc: %d lines -> %s"):format(#rows, out))
else
	require("@lune/stdio").write(text)
end
