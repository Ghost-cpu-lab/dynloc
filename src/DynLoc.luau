--!strict
--[[
	DynLoc - translate the text your scripts BUILD at run time.

	Roblox's AutoLocalize only translates a label when its whole Text is an exact entry of a LocalizationTable.
	Games build most of their text at run time:

		label.Text = "Placed " .. pet.Name .. " in your base! (+" .. fmt(income) .. "/s)"

	DynLoc reads the same LocalizationTable, turns every entry that has placeholders into a matcher, and gives back
	the translation of such built lines:

		"Placed {1} in your base! (+{2}/s)"  ->  "{1} colocado na sua base! (+{2}/s)"

	It also handles rich text (translates the runs between tags), multi-line text, arguments that are themselves
	translatable ("Your Bamboo Rod" -> "Sua Vara de Bambu"), and long known sentences inside a bigger line.

	This module is pure Luau: no Roblox services. It runs in Roblox and in Lune (the test suite uses Lune).

	API
		DynLoc.new(entries, column) -> Translator      entries = LocalizationTable:GetEntries() shape
		DynLoc.fromLocalizationTable(tbl, column)      convenience wrapper (Roblox only)
		DynLoc.columns(entries) -> { string }          every language column present in the entries
		DynLoc.columnFor(localeId, columns) -> string?  "pt-br" -> "pt-br" or "pt"; "zh-tw" -> "zh-hant"...
		translator:translate(text) -> string?          nil when nothing changes
		translator:exact(text) -> string?              exact-entry lookup only
		translator:engineHandles(text) -> boolean      true when AutoLocalize already shows this exact line
		translator:stats() -> { exact, templates, fragments, column }

	License: MIT
]]

local DynLoc = {}
DynLoc.VERSION = "0.1.0"

export type Entry = {
	Key: string?,
	Source: string?,
	Context: string?,
	Example: string?,
	Values: { [string]: string }?,
}

type Template = {
	pattern: string, -- anchored Lua pattern with one capture per placeholder
	probe: string, -- the longest literal piece: a cheap plain find before the pattern match
	out: string, -- translated text with {1}/{name} placeholders
	order: { string }, -- placeholder key of each capture, in source order
	literal: number, -- total fixed characters: more = more specific
}

type Fragment = { from: string, to: string, fromPattern: string, toRepl: string }

export type Options = {
	cacheMax: number?, -- translated strings remembered (default 3000)
	fragmentMinLength: number?, -- shortest known sentence replaced inside a bigger line (default 12)
	maxArgDepth: number?, -- how deep arguments are themselves translated as lines (default 2)
}

local Translator = {}
Translator.__index = Translator

export type Translator = typeof(setmetatable(
	{} :: {
		column: string?,
		_exact: { [string]: string },
		_templates: { Template },
		_fragments: { Fragment },
		_cache: { [string]: string | false },
		_cacheSize: number,
		_cacheMax: number,
		_maxArgDepth: number,
	},
	Translator
))

local MAGIC = "[%(%)%.%%%+%-%*%?%[%]%^%$]"

local function escapePattern(s: string): string
	return (string.gsub(s, MAGIC, "%%%0"))
end

local function escapeReplacement(s: string): string
	return (string.gsub(s, "%%", "%%%%"))
end

local function trimSplit(s: string): (string, string, string)
	local lead, core, trail = string.match(s, "^(%s*)(.-)(%s*)$")
	return lead :: string, core :: string, trail :: string
end

local function compileTemplate(source: string, translated: string): Template?
	local order: { string } = {}
	local pieces: { string } = {}
	local literal = 0
	local probe = ""
	local last = 1
	for startPos, key, endPos in string.gmatch(source, "(){([%w_]+)}()") do
		local lit = string.sub(source, last, (startPos :: number) - 1)
		if lit == "" and #order > 0 then
			return nil -- two holes side by side cannot be split reliably
		end
		table.insert(pieces, escapePattern(lit))
		literal += #lit
		if #lit > #probe then
			probe = lit
		end
		table.insert(pieces, "(.-)")
		table.insert(order, key :: string)
		last = endPos :: number
	end
	local tail = string.sub(source, last)
	table.insert(pieces, escapePattern(tail))
	literal += #tail
	if #tail > #probe then
		probe = tail
	end
	-- a template needs real words around its holes, or it would match everything ("{1}!", "x{1}")
	if #order == 0 or not string.find(probe, "%a%a") then
		return nil
	end
	return {
		pattern = "^" .. table.concat(pieces) .. "$",
		probe = probe,
		out = translated,
		order = order,
		literal = literal,
	}
end

-- "$1.5K", "12.3 kg", "x2", "3/10", "1:30" carry no words: they are skipped without any lookup
local function hasWords(text: string): boolean
	local stripped = string.gsub(text, "<[^>]*>", "")
	stripped = string.gsub(stripped, "%d[%d%.,]*%s*%a?%a?", "")
	return string.find(stripped, "%a%a") ~= nil
end
DynLoc.hasWords = hasWords

--[[ Builds a translator for one language column. ]]
function DynLoc.new(entries: { Entry }, column: string?, options: Options?): Translator
	local opts: Options = options or {}
	local self = setmetatable({
		column = column,
		_exact = {},
		_templates = {},
		_fragments = {},
		_cache = {},
		_cacheSize = 0,
		_cacheMax = opts.cacheMax or 3000,
		_maxArgDepth = opts.maxArgDepth or 2,
	}, Translator)
	if not column then
		return self
	end
	local minFragment = opts.fragmentMinLength or 12
	for _, e in entries do
		local source = e.Source
		local values = e.Values
		local value = values and values[column]
		if type(source) == "string" and type(value) == "string" and value ~= "" and source ~= "" then
			if string.find(source, "{[%w_]+}") then
				local t = compileTemplate(source, value)
				if t then
					table.insert(self._templates, t)
				end
			else
				self._exact[source] = value
				if #source >= minFragment and string.find(source, " ", 1, true) then
					table.insert(self._fragments, {
						from = source,
						to = value,
						fromPattern = escapePattern(source),
						toRepl = escapeReplacement(value),
					})
				end
			end
		end
	end
	-- most specific first: more fixed text = less chance of a wrong match
	table.sort(self._templates, function(a: Template, b: Template)
		return a.literal > b.literal
	end)
	table.sort(self._fragments, function(a: Fragment, b: Fragment)
		return #a.from > #b.from
	end)
	return self
end

--[[ Convenience for Roblox: DynLoc.fromLocalizationTable(LocalizationService.GameText, "pt") ]]
function DynLoc.fromLocalizationTable(tbl: any, column: string?, options: Options?): Translator
	return DynLoc.new(tbl:GetEntries(), column, options)
end

--[[ Every language column used by the entries, sorted. ]]
function DynLoc.columns(entries: { Entry }): { string }
	local seen: { [string]: boolean } = {}
	local list: { string } = {}
	for _, e in entries do
		if e.Values then
			for code in e.Values do
				if not seen[code] then
					seen[code] = true
					table.insert(list, code)
				end
			end
		end
	end
	table.sort(list)
	return list
end

--[[
	Picks the column for a Roblox LocaleId.
	Exact column first ("pt-br"), then the language ("pt"). Chinese maps the regional ids to the script columns
	Roblox uses: zh-tw / zh-hk / zh-mo / *hant* -> "zh-hant", other zh -> "zh-hans" (also tries "zh-tw"/"zh-cn").
	Returns nil when no column fits (for example the source language): there is nothing to translate.
]]
function DynLoc.columnFor(localeId: string?, columns: { string }): string?
	local id = string.lower(localeId or "")
	if id == "" then
		return nil
	end
	local has: { [string]: boolean } = {}
	for _, c in columns do
		has[string.lower(c)] = true
	end
	if has[id] then
		return id
	end
	if string.sub(id, 1, 2) == "zh" then
		local traditional = string.find(id, "hant", 1, true) ~= nil or id == "zh-tw" or id == "zh-hk" or id == "zh-mo"
		local candidates = if traditional then { "zh-hant", "zh-tw", "zh-hk" } else { "zh-hans", "zh-cn", "zh-sg" }
		for _, c in candidates do
			if has[c] then
				return c
			end
		end
		return if has.zh then "zh" else nil
	end
	local lang = string.match(id, "^(%a+)")
	if lang and has[lang] then
		return lang
	end
	-- a regional column of the same language ("es" player, table only has "es-es")
	if lang then
		local best: string? = nil
		for c in has do
			if string.match(c, "^(%a+)") == lang and (best == nil or c < best) then
				best = c
			end
		end
		return best
	end
	return nil
end

function Translator.exact(self: Translator, text: string): string?
	return self._exact[text]
end

function Translator.engineHandles(self: Translator, text: string): boolean
	return self._exact[text] ~= nil and not string.find(text, "<", 1, true)
end

function Translator.stats(self: Translator)
	local n = 0
	for _ in self._exact do
		n += 1
	end
	return { column = self.column, exact = n, templates = #self._templates, fragments = #self._fragments }
end

local translateLine: (Translator, string, number) -> string?

local function translateArg(self: Translator, arg: string, depth: number): string
	local lead, core, trail = trimSplit(arg)
	if core == "" then
		return arg
	end
	local hit = self._exact[core]
	if hit then
		return lead .. hit .. trail
	end
	if depth < self._maxArgDepth then
		local t = translateLine(self, core, depth + 1)
		if t then
			return lead .. t .. trail
		end
	end
	return arg
end

local function tryTemplates(self: Translator, text: string, depth: number): string?
	for _, t in self._templates do
		if string.find(text, t.probe, 1, true) then
			local caps = { string.match(text, t.pattern) }
			if #caps > 0 then
				local args: { [string]: string } = {}
				for i, key in t.order do
					args[key] = translateArg(self, caps[i] :: string, depth)
				end
				local out = string.gsub(t.out, "{([%w_]+)}", function(key: string)
					return args[key] or ("{" .. key .. "}")
				end)
				return out
			end
		end
	end
	return nil
end

local function tryFragments(self: Translator, text: string): string?
	local out = text
	local changed = false
	for _, f in self._fragments do
		if #f.from <= #out and string.find(out, f.from, 1, true) then
			out = string.gsub(out, f.fromPattern, f.toRepl)
			changed = true
		end
	end
	return if changed then out else nil
end

-- one plain line (no rich-text handling)
translateLine = function(self: Translator, text: string, depth: number): string?
	local hit = self._exact[text]
	if hit then
		return hit
	end
	local t = tryTemplates(self, text, depth)
	if t then
		return t
	end
	if depth == 0 then
		return tryFragments(self, text)
	end
	return nil
end

-- rich text that is not a table line as a whole: translate each run between the tags
local function translateRuns(self: Translator, text: string): string?
	local parts: { string } = {}
	local changed = false
	local pos = 1
	while true do
		local s, e = string.find(text, "<[^>]*>", pos)
		local run = string.sub(text, pos, if s then s - 1 else #text)
		local lead, core, trail = trimSplit(run)
		local t = if core ~= "" and hasWords(core) then translateLine(self, core, 0) else nil
		if t then
			changed = true
			table.insert(parts, lead .. t .. trail)
		else
			table.insert(parts, run)
		end
		if not s then
			break
		end
		table.insert(parts, string.sub(text, s, e :: number))
		pos = (e :: number) + 1
	end
	return if changed then table.concat(parts) else nil
end

local function translateLines(self: Translator, text: string): string?
	local changed = false
	local lines = string.split(text, "\n")
	for i, line in lines do
		local t = if line ~= "" then translateLine(self, line, 0) else nil
		if t then
			lines[i] = t
			changed = true
		end
	end
	return if changed then table.concat(lines, "\n") else nil
end

--[[ Translation of a runtime string, or nil when there is nothing to change. Results are cached. ]]
function Translator.translate(self: Translator, text: string): string?
	if not self.column or text == "" then
		return nil
	end
	local cached = self._cache[text]
	if cached ~= nil then
		return cached or nil
	end
	local result: string? = nil
	if hasWords(text) then
		result = translateLine(self, text, 0)
		if not result and string.find(text, "<", 1, true) then
			result = translateRuns(self, text)
		end
		if not result and string.find(text, "\n", 1, true) then
			result = translateLines(self, text)
		end
	end
	if result == text then
		result = nil
	end
	self._cacheSize += 1
	if self._cacheSize > self._cacheMax then
		self._cache, self._cacheSize = {}, 1
	end
	self._cache[text] = result or false
	return result
end

return DynLoc
