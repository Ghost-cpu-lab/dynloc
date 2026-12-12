--[[
	DynLocClient - shows built-at-run-time text in the player's language. Put it in StarterPlayerScripts.

	Fixed lines ("SHOP") are still translated by the engine (AutoLocalize), so `label.Text == "SHOP"` checks in your
	scripts keep working. This script only rewrites labels whose text the engine cannot match: built lines, rich text,
	multi-line text, ProximityPrompt texts. Players whose language has no column: the script does nothing.

	Settings are attributes on this script (all optional):
		TableName (string)       LocalizationTable under LocalizationService. Default "GameText".
		ScanWorkspace (boolean)  also translate SurfaceGui / BillboardGui / prompts in the world. Default true.
	Testing another language in Studio: set the attribute DynLocOverride = "es" on the Player (from the server).
	Labels whose AutoLocalize you turned off (player names, codes) are never touched.

	License: MIT
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LocalizationService = game:GetService("LocalizationService")

local DynLoc = require(ReplicatedStorage:WaitForChild("DynLoc"))

local TABLE_NAME = script:GetAttribute("TableName") or "GameText"
local SCAN_WORKSPACE = script:GetAttribute("ScanWorkspace") ~= false
local OVERRIDE_ATTRIBUTE = "DynLocOverride"

local player = Players.LocalPlayer
local tbl = LocalizationService:WaitForChild(TABLE_NAME, 30)
if not (tbl and tbl:IsA("LocalizationTable")) then
	warn("[DynLoc] LocalizationService." .. TABLE_NAME .. " not found: nothing to do")
	return
end

local entries = tbl:GetEntries()
local columns = DynLoc.columns(entries)

local translator = DynLoc.new(entries, nil)
local active = false
local fullMode = false -- the engine is not translating (override differs from the real locale): we write fixed lines too

local managed = setmetatable({}, { __mode = "k" }) -- [label] = the text we wrote
local tracked = setmetatable({}, { __mode = "k" })
local prompts = setmetatable({}, { __mode = "k" }) -- [prompt] = { [property] = the text we wrote }

local function apply(obj: TextLabel | TextButton)
	if not active then
		return
	end
	local text = obj.Text
	if text == "" or text == managed[obj] then
		return
	end
	if managed[obj] == nil and not obj.AutoLocalize then
		return -- translation turned off on purpose
	end
	if not fullMode and translator:engineHandles(text) then
		if managed[obj] ~= nil then -- hand the label back to the engine
			managed[obj] = nil
			obj.AutoLocalize = true
		end
		return
	end
	local out = translator:translate(text)
	if out then
		managed[obj] = out
		obj.AutoLocalize = false -- keeps Roblox's automatic text capture away from translated text
		obj.Text = out
	elseif managed[obj] ~= nil then
		managed[obj] = nil
		obj.AutoLocalize = true
	end
end

local function applyPrompt(prompt: ProximityPrompt)
	if not active then
		return
	end
	local mine = prompts[prompt]
	for _, prop in { "ActionText", "ObjectText" } do
		local text = (prompt :: any)[prop]
		if text ~= "" and text ~= mine[prop] and (fullMode or not translator:engineHandles(text)) then
			local out = translator:translate(text)
			if out then
				mine[prop] = out
				;(prompt :: any)[prop] = out
			end
		end
	end
end

local function consider(obj: Instance)
	if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and not tracked[obj] then
		tracked[obj] = true
		obj:GetPropertyChangedSignal("Text"):Connect(function()
			apply(obj)
		end)
		apply(obj)
	elseif obj:IsA("ProximityPrompt") and not prompts[obj] then
		prompts[obj] = {}
		obj:GetPropertyChangedSignal("ActionText"):Connect(function()
			applyPrompt(obj)
		end)
		obj:GetPropertyChangedSignal("ObjectText"):Connect(function()
			applyPrompt(obj)
		end)
		applyPrompt(obj)
	end
end

local function scan(root: Instance, chunk: number?)
	for i, obj in root:GetDescendants() do
		consider(obj)
		if chunk and i % chunk == 0 then
			task.wait() -- big maps: spread the first pass over a few frames
		end
	end
end

local function refreshAll()
	for obj in tracked do
		if obj.Parent then
			if managed[obj] ~= nil then
				-- the source text is gone; it comes back the next time a script writes the label
				managed[obj] = nil
				obj.AutoLocalize = true
			end
			apply(obj)
		end
	end
	for prompt in prompts do
		if prompt.Parent then
			applyPrompt(prompt)
		end
	end
end

local function chooseLocale(): boolean
	local override = player:GetAttribute(OVERRIDE_ATTRIBUTE)
	local real = player.LocaleId
	local locale = if type(override) == "string" and override ~= "" then override else real
	local column = DynLoc.columnFor(locale, columns)
	translator = DynLoc.new(entries, column)
	active = column ~= nil
	fullMode = active and column ~= DynLoc.columnFor(real, columns)
	return active
end

local started = false
local function start()
	if started then
		return
	end
	started = true
	local playerGui = player:WaitForChild("PlayerGui")
	playerGui.DescendantAdded:Connect(consider)
	scan(playerGui)
	if SCAN_WORKSPACE then
		workspace.DescendantAdded:Connect(consider)
		task.spawn(scan, workspace, 4000)
	end
end

local function onLocaleChanged()
	if chooseLocale() then
		start()
	end
	refreshAll()
end

player:GetPropertyChangedSignal("LocaleId"):Connect(onLocaleChanged)
player:GetAttributeChangedSignal(OVERRIDE_ATTRIBUTE):Connect(onLocaleChanged)
LocalizationService:GetPropertyChangedSignal("RobloxLocaleId"):Connect(onLocaleChanged)

if chooseLocale() then
	start()
end
