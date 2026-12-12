--!strict
-- Finds the player-facing text in Luau source:
--   * concatenation chains   "Placed " .. pet.Name .. " in your base!"   -> "Placed {1} in your base!"
--   * string.format          ("Lv.%d (+%s/rep)"):format(a, b)            -> "Lv.{1} (+{2}/rep)"
--   * interpolated strings   `Hello {name}!`                              -> "Hello {1}!"
--   * plain literals         "Waiting for a bite..."
-- It is a heuristic scanner, not a compiler: it keeps what looks like text and drops what looks like code
-- (service names, asset ids, attribute keys). Review the output before you send it to translators.

local lexer = require("./lexer")
type Token = lexer.Token

export type Found = {
	source: string, -- the table Source: literal text with {1}, {2}... holes
	kind: "literal" | "concat" | "format" | "interp" | "gui",
	where: string, -- "file:line" or instance path
}

local Extract = {}

-- calls whose string argument is code, not text
local CODE_CALLS = {
	GetService = true, FindFirstChild = true, WaitForChild = true, FindFirstChildOfClass = true,
	FindFirstChildWhichIsA = true, FindFirstAncestor = true, FindFirstAncestorOfClass = true, IsA = true,
	GetAttribute = true, SetAttribute = true, GetAttributeChangedSignal = true, GetPropertyChangedSignal = true,
	new = true, require = true, GetDataStore = true, GetOrderedDataStore = true, HasTag = true, AddTag = true,
	RemoveTag = true, GetTagged = true, GetInstanceAddedSignal = true, GetInstanceRemovedSignal = true,
	BindToRenderStep = true, UnbindFromRenderStep = true, GetDescendants = true, FindFirstDescendant = true,
	warn = true, print = true, error = true, assert = true, LoadAnimation = true, Fire = true, Invoke = true,
	FireServer = true, FireClient = true, FireAllClients = true, InvokeServer = true, fromHex = true, find = true,
	match = true, gmatch = true, gsub = true, sub = true, split = true, byte = true, rep = true, char = true,
	GetMarkerReachedSignal = true, PlaySound = true, SetCore = false,
}

local function hasLetters(s: string): boolean
	return string.find(s, "%a%a") ~= nil
end

-- asset ids, URLs, colours, module paths, snake/camel identifiers
local function isCodey(t: string): boolean
	return string.find(t, "^%a[%w+.-]*://") ~= nil
		or string.find(t, "rbxasset") ~= nil
		or string.find(t, "^#?%x%x%x%x%x%x$") ~= nil
		or (string.find(t, "^[%w_]+%.[%w_.]+$") ~= nil)
		or (not string.find(t, " ") and (string.find(t, "_") ~= nil or string.find(t, "%l%u") ~= nil))
		or (string.find(t, "^[%w_]*/[%w_/]*$") ~= nil)
end

-- does a literal look like something a player reads?
function Extract.looksLikeText(s: string): boolean
	local t = string.match(s, "^%s*(.-)%s*$") :: string
	if t == "" or not hasLetters(t) or isCodey(t) then
		return false
	end
	if string.find(t, " ") then
		return true -- words with spaces: text
	end
	if string.find(t, "^[%u%d%p]+$") and #t >= 2 then
		return true -- SHOP, CAST!, NEW!
	end
	if string.find(t, "[!?.:]$") then
		return true -- Ready!  Wait...
	end
	return false -- a single plain word ("Frame", "Health") is usually a name in code
end

-- a piece of a built line: "Level " and " in your base!" count, "Player_" and "rbxassetid://" do not
local function pieceIsText(p: string): boolean
	if Extract.looksLikeText(p) then
		return true
	end
	local t = string.match(p, "^%s*(.-)%s*$") :: string
	return hasLetters(t) and string.find(p, "%s") ~= nil and not isCodey(t)
end

local function piecesToSource(pieces: { string | false }): (string, boolean)
	-- pieces: literal strings, false = hole; side-by-side holes become one
	local out = {}
	local hole = 0
	local text = false
	local lastWasHole = false
	for _, p in pieces do
		if p == false then
			if not lastWasHole then
				hole += 1
				table.insert(out, "{" .. hole .. "}")
			end
			lastWasHole = true
		elseif p ~= "" then
			if pieceIsText(p :: string) then
				text = true
			end
			table.insert(out, p :: string)
			lastWasHole = false
		end
	end
	return table.concat(out), text and hole > 0
end

-- format spec -> hole; "%%" -> "%"
local function formatToPieces(fmt: string): ({ string | false }, number)
	local pieces: { string | false } = {}
	local holes = 0
	local buf = {}
	local i = 1
	while i <= #fmt do
		local c = string.sub(fmt, i, i)
		if c == "%" then
			if string.sub(fmt, i + 1, i + 1) == "%" then
				table.insert(buf, "%")
				i += 2
			else
				local spec = string.match(fmt, "^%%[-+ #0]*%d*%.?%d*[sdifgGeExXqcuoaA]", i)
				if spec then
					table.insert(pieces, table.concat(buf))
					buf = {}
					table.insert(pieces, false)
					holes += 1
					i += #spec
				else
					table.insert(buf, c)
					i += 1
				end
			end
		else
			table.insert(buf, c)
			i += 1
		end
	end
	table.insert(pieces, table.concat(buf))
	return pieces, holes
end

local CLOSE = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local UNARY = { ["-"] = true, ["#"] = true, ["not"] = true }
local ARITH = { ["+"] = true, ["-"] = true, ["*"] = true, ["/"] = true, ["//"] = true, ["%"] = true, ["^"] = true }

local function skipBalanced(toks: { Token }, i: number): number?
	-- toks[i] is an opening bracket; returns the index after its match
	local open = toks[i].value
	local close = CLOSE[open]
	local depth = 0
	local j = i
	while j <= #toks do
		local t = toks[j]
		if t.kind == "op" then
			if t.value == open then
				depth += 1
			elseif t.value == close then
				depth -= 1
				if depth == 0 then
					return j + 1
				end
			end
		end
		j += 1
	end
	return nil
end

local function isOp(t: Token?, v: string): boolean
	return t ~= nil and t.kind == "op" and t.value == v
end

-- unary* primary suffix* ; returns the index after it
local function parseSimple(toks: { Token }, i: number): number?
	local t = toks[i]
	while t and ((t.kind == "op" or t.kind == "keyword") and UNARY[t.value]) do
		i += 1
		t = toks[i]
	end
	if not t then
		return nil
	end
	local j: number?
	if t.kind == "string" or t.kind == "interp" or t.kind == "name" or t.kind == "number" then
		j = i + 1
	elseif t.kind == "keyword" and (t.value == "nil" or t.value == "true" or t.value == "false") then
		j = i + 1
	elseif t.kind == "op" and (t.value == "(" or t.value == "{") then
		j = skipBalanced(toks, i)
	elseif isOp(t, "...") then
		j = i + 1
	end
	if not j then
		return nil
	end
	-- suffixes (not after a literal: "a":upper() is fine, "a" "b" is not valid anyway)
	while true do
		local s = toks[j :: number]
		if not s then
			break
		end
		if isOp(s, ".") and toks[(j :: number) + 1] and toks[(j :: number) + 1].kind == "name" then
			j = (j :: number) + 2
		elseif isOp(s, ":") and toks[(j :: number) + 1] and toks[(j :: number) + 1].kind == "name" then
			j = (j :: number) + 2
		elseif isOp(s, "[") or isOp(s, "(") or (isOp(s, "{") and t.kind ~= "string") then
			j = skipBalanced(toks, j :: number)
			if not j then
				return nil
			end
		elseif s.kind == "string" and t.kind == "name" then
			j = (j :: number) + 1 -- f"text" call
		else
			break
		end
	end
	return j
end

local function parseOperand(toks: { Token }, i: number): number?
	local j = parseSimple(toks, i)
	while j and toks[j] and toks[j].kind == "op" and ARITH[toks[j].value] do
		j = parseSimple(toks, j + 1)
	end
	return j
end

local function operandPieces(toks: { Token }, a: number, b: number, out: { string | false })
	-- tokens a..b-1 form one operand
	if b - a == 1 then
		local t = toks[a]
		if t.kind == "string" then
			table.insert(out, t.value)
			return
		elseif t.kind == "interp" then
			local parts = t.parts :: { string }
			for k, p in parts do
				table.insert(out, p)
				if k < #parts then
					table.insert(out, false)
				end
			end
			return
		end
	end
	table.insert(out, false)
end

-- messages for developers, not players
local DEV_CALLS = { warn = true, print = true, error = true, assert = true, Log = true, debugLog = true }

-- the call whose argument list contains toks[i] ("warn" in warn("a" .. b)): its name and the index of that name
local function enclosingCall(toks: { Token }, i: number): (string?, number)
	local depth = 0
	local j = i - 1
	local limit = math.max(1, i - 400)
	while j >= limit do
		local t = toks[j]
		if t.kind == "op" then
			if t.value == ")" or t.value == "]" or t.value == "}" then
				depth += 1
			elseif t.value == "(" or t.value == "[" or t.value == "{" then
				if depth == 0 then
					if t.value ~= "(" then
						return nil, j
					end
					local q = toks[j - 1]
					if q and q.kind == "name" then
						return q.value, j - 1
					end
					return nil, j
				end
				depth -= 1
			end
		elseif t.kind == "keyword" and depth == 0 and (t.value == "local" or t.value == "end" or t.value == "then" or t.value == "do" or t.value == "return") then
			return nil, j
		end
		j -= 1
	end
	return nil, j
end

local function forDevelopers(toks: { Token }, i: number): boolean
	-- up to three calls outward: print(string.format("...", x)) is still for developers
	local at = i
	for _ = 1, 3 do
		local name, pos = enclosingCall(toks, at)
		if name == nil then
			return false
		end
		if DEV_CALLS[name] then
			return true
		end
		at = pos
	end
	return false
end

local function previousCallName(toks: { Token }, i: number): string?
	-- toks[i] is a string; is it the first argument of name(...) / :name(...)?
	local p = toks[i - 1]
	if isOp(p, "(") then
		local q = toks[i - 2]
		if q and q.kind == "name" then
			return q.value
		end
	elseif p and p.kind == "name" then
		return p.value -- f"text"
	end
	return nil
end

--[[ Scans one Luau source. `where` prefixes the locations ("ShopClient.client.luau"). ]]
function Extract.fromSource(src: string, where: string): { Found }
	local toks = lexer.tokenize(src)
	local found: { Found } = {}
	local used: { [number]: boolean } = {} -- string tokens already part of a template
	local chainStarts: { [number]: boolean } = {}

	local function add(source: string, kind, tokenIndex: number)
		if forDevelopers(toks, tokenIndex) then
			return
		end
		table.insert(found, { source = source, kind = kind, where = where .. ":" .. toks[tokenIndex].line })
	end

	-- string.format / ("..."):format / s:format
	for i, t in toks do
		if t.kind == "string" then
			local fmtCall = false
			if isOp(toks[i - 1], "(") then
				local n1, n2, n3 = toks[i - 2], toks[i - 3], toks[i - 4]
				if n1 and n1.kind == "name" and n1.value == "format" and isOp(n2, ".") and n3 and n3.value == "string" then
					fmtCall = true
				end
			end
			if isOp(toks[i - 1], "(") and isOp(toks[i + 1], ")") and isOp(toks[i + 2], ":") then
				local m = toks[i + 3]
				if m and m.kind == "name" and m.value == "format" then
					fmtCall = true
				end
			end
			if fmtCall and string.find(t.value, "%%") then
				local pieces, holes = formatToPieces(t.value)
				if holes > 0 then
					local source, isText = piecesToSource(pieces)
					if isText then
						add(source, "format", i)
						used[i] = true
					end
				end
			end
		end
	end

	-- concatenation chains
	local i = 1
	while i <= #toks do
		if not chainStarts[i] then
			local j = parseOperand(toks, i)
			if j and isOp(toks[j], "..") then
				local pieces: { string | false } = {}
				local starts = { i }
				local a = i
				local b = j
				local ok = true
				while true do
					operandPieces(toks, a, b, pieces)
					if not isOp(toks[b], "..") then
						break
					end
					a = b + 1
					local nb = parseOperand(toks, a)
					if not nb then
						ok = false
						break
					end
					table.insert(starts, a)
					b = nb
				end
				if ok then
					for _, s in starts do
						chainStarts[s] = true
					end
					local source, isText = piecesToSource(pieces)
					if isText then
						add(source, "concat", i)
						for k = i, b - 1 do
							if toks[k].kind == "string" then
								used[k] = true
							end
						end
					end
				end
			end
		end
		i += 1
	end

	-- interpolated strings and plain literals
	for k, t in toks do
		if used[k] then
			continue
		end
		if t.kind == "interp" then
			local pieces: { string | false } = {}
			operandPieces(toks, k, k + 1, pieces)
			local source, isText = piecesToSource(pieces)
			if isText then
				add(source, "interp", k)
			end
		elseif t.kind == "string" then
			local call = previousCallName(toks, k)
			local isKey = isOp(toks[k - 1], "[") and isOp(toks[k + 1], "]")
			local isComparison = isOp(toks[k - 1], "==") or isOp(toks[k - 1], "~=") or isOp(toks[k + 1], "==") or isOp(toks[k + 1], "~=")
			if not (call and CODE_CALLS[call]) and not isKey and not isComparison and Extract.looksLikeText(t.value) then
				add(t.value, "literal", k)
			end
		end
	end
	return found
end

--[[ Merges results: one row per Source, first location kept, count of uses. ]]
function Extract.dedupe(list: { Found }): { Found & { uses: number } }
	local bySource: { [string]: Found & { uses: number } } = {}
	local order: { Found & { uses: number } } = {}
	for _, f in list do
		local row = bySource[f.source]
		if row then
			row.uses += 1
		else
			local r = { source = f.source, kind = f.kind, where = f.where, uses = 1 }
			bySource[f.source] = r
			table.insert(order, r)
		end
	end
	return order
end

return Extract
