--!strict
-- A small Luau tokenizer: enough to find string literals, `..` chains, string.format calls and interpolated strings.
-- Comments are dropped. Strings are decoded (escapes resolved). Interpolated strings keep their text pieces and the
-- number of expressions between them.

export type Token = {
	kind: "string" | "interp" | "name" | "keyword" | "number" | "op",
	value: string, -- decoded string / name / operator text
	parts: { string }?, -- interp: literal pieces, #parts = holes + 1
	line: number,
}

local KEYWORDS = {}
for _, k in
	{
		"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in", "local", "nil",
		"not", "or", "repeat", "return", "then", "true", "until", "while", "continue", "export", "type",
	}
do
	KEYWORDS[k] = true
end

local OPS3 = { ["..."] = true, ["..="] = true, ["//="] = true }
local OPS2 = {
	[".."] = true, ["=="] = true, ["~="] = true, ["<="] = true, [">="] = true, ["::"] = true, ["->"] = true,
	["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true, ["%="] = true, ["^="] = true, ["//"] = true,
}

local ESCAPES = { n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["`"] = "`", ["{"] = "{", ["}"] = "}", ["\n"] = "\n" }

local function decodeEscape(src: string, i: number): (string, number)
	-- src[i] is the character after the backslash; returns (decoded, next index)
	local c = string.sub(src, i, i)
	if ESCAPES[c] then
		return ESCAPES[c], i + 1
	elseif c == "x" then
		local hex = string.sub(src, i + 1, i + 2)
		return string.char(tonumber(hex, 16) or 63), i + 3
	elseif c == "z" then
		local j = i + 1
		while string.find(string.sub(src, j, j), "^%s") do
			j += 1
		end
		return "", j
	elseif c == "u" then
		local hex, close = string.match(src, "^{(%x+)}()", i + 1)
		if hex then
			return utf8.char(tonumber(hex, 16) :: number), close :: number
		end
		return "u", i + 1
	elseif string.find(c, "%d") then
		local digits = string.match(src, "^%d%d?%d?", i) :: string
		return string.char(math.min(255, tonumber(digits) :: number)), i + #digits
	end
	return c, i + 1
end

local function tokenize(src: string): { Token }
	local tokens: { Token } = {}
	local i = 1
	local n = #src
	local line = 1
	local function push(kind, value, extra: { string }?)
		table.insert(tokens, { kind = kind, value = value, parts = extra, line = line })
	end
	local function countLines(s: string)
		local _, k = string.gsub(s, "\n", "")
		line += k
	end
	while i <= n do
		local c = string.sub(src, i, i)
		if c == "\n" then
			line += 1
			i += 1
		elseif string.find(c, "^%s") then
			i += 1
		elseif string.sub(src, i, i + 1) == "--" then
			local eqs = string.match(src, "^%[(=*)%[", i + 2)
			if eqs then
				local close = "]" .. eqs .. "]"
				local s, e = string.find(src, close, i + 4 + #eqs, true)
				local stop = e or n
				countLines(string.sub(src, i, stop))
				i = stop + 1
			else
				local e = string.find(src, "\n", i, true)
				i = e or n + 1
			end
		elseif c == "[" and string.match(src, "^%[=*%[", i) then
			local eqs = string.match(src, "^%[(=*)%[", i) :: string
			local open = 2 + #eqs
			local close = "]" .. eqs .. "]"
			local s, e = string.find(src, close, i + open, true)
			local stop = s or n + 1
			local body = string.sub(src, i + open, stop - 1)
			if string.sub(body, 1, 1) == "\n" then
				body = string.sub(body, 2)
			end
			push("string", body)
			countLines(string.sub(src, i, (e or n)))
			i = (e or n) + 1
		elseif c == '"' or c == "'" then
			local buf = {}
			local j = i + 1
			while j <= n do
				local d = string.sub(src, j, j)
				if d == "\\" then
					local dec, nxt = decodeEscape(src, j + 1)
					if dec == "\n" and string.sub(src, j + 1, j + 1) == "\n" then
						line += 1
					end
					table.insert(buf, dec)
					j = nxt
				elseif d == c or d == "\n" then
					break
				else
					table.insert(buf, d)
					j += 1
				end
			end
			push("string", table.concat(buf))
			i = j + 1
		elseif c == "`" then
			local parts = {}
			local buf = {}
			local j = i + 1
			while j <= n do
				local d = string.sub(src, j, j)
				if d == "\\" then
					local dec, nxt = decodeEscape(src, j + 1)
					table.insert(buf, dec)
					j = nxt
				elseif d == "`" then
					break
				elseif d == "{" then
					table.insert(parts, table.concat(buf))
					buf = {}
					local depth = 1
					j += 1
					while j <= n and depth > 0 do
						local e = string.sub(src, j, j)
						if e == "{" then
							depth += 1
						elseif e == "}" then
							depth -= 1
						elseif e == "\n" then
							line += 1
						end
						j += 1
					end
				else
					if d == "\n" then
						line += 1
					end
					table.insert(buf, d)
					j += 1
				end
			end
			table.insert(parts, table.concat(buf))
			if #parts == 1 then
				push("string", parts[1])
			else
				push("interp", table.concat(parts, "{}"), parts)
			end
			i = j + 1
		elseif string.find(c, "[%a_]") then
			local word = string.match(src, "^[%w_]+", i) :: string
			push(if KEYWORDS[word] then "keyword" else "name", word)
			i += #word
		elseif string.find(c, "%d") or (c == "." and string.find(string.sub(src, i + 1, i + 1), "%d")) then
			local num = string.match(src, "^0[xX][%x_]+", i)
				or string.match(src, "^0[bB][01_]+", i)
				or string.match(src, "^%d*%.?[%d_]*[eE][%+%-]?%d+", i)
				or string.match(src, "^[%d_]*%.?[%d_]+", i)
				or c
			push("number", num)
			i += #num
		else
			local three = string.sub(src, i, i + 2)
			local two = string.sub(src, i, i + 1)
			if OPS3[three] then
				push("op", three)
				i += 3
			elseif OPS2[two] then
				push("op", two)
				i += 2
			else
				push("op", c)
				i += 1
			end
		end
	end
	return tokens
end

return { tokenize = tokenize }
