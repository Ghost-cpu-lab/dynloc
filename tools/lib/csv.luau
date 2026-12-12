--!strict
-- RFC 4180 CSV: quoted fields, doubled quotes, newlines inside quotes. Roblox's localization CSV uses this format.

local Csv = {}

function Csv.parse(text: string): { { string } }
	local rows: { { string } } = {}
	local row: { string } = {}
	local field = {}
	local i = 1
	local n = #text
	local quoted = false
	if string.sub(text, 1, 3) == "\239\187\191" then
		i = 4 -- UTF-8 BOM
	end
	while i <= n do
		local c = string.sub(text, i, i)
		if quoted then
			if c == '"' then
				if string.sub(text, i + 1, i + 1) == '"' then
					table.insert(field, '"')
					i += 1
				else
					quoted = false
				end
			else
				table.insert(field, c)
			end
		elseif c == '"' then
			quoted = true
		elseif c == "," then
			table.insert(row, table.concat(field))
			field = {}
		elseif c == "\n" or c == "\r" then
			if c == "\r" and string.sub(text, i + 1, i + 1) == "\n" then
				i += 1
			end
			table.insert(row, table.concat(field))
			field = {}
			table.insert(rows, row)
			row = {}
		else
			table.insert(field, c)
		end
		i += 1
	end
	if #field > 0 or #row > 0 then
		table.insert(row, table.concat(field))
		table.insert(rows, row)
	end
	return rows
end

local function quote(s: string): string
	if string.find(s, '[,"\r\n]') or string.find(s, "^%s") or string.find(s, "%s$") then
		return '"' .. string.gsub(s, '"', '""') .. '"'
	end
	return s
end

function Csv.encode(rows: { { string } }): string
	local out = {}
	for _, row in rows do
		local cells = {}
		for k, cell in row do
			cells[k] = quote(cell)
		end
		table.insert(out, table.concat(cells, ","))
	end
	return table.concat(out, "\n") .. "\n"
end

--[[ Rows -> list of records keyed by the header row. ]]
function Csv.records(rows: { { string } }): ({ string }, { { [string]: string } })
	local header = rows[1] or {}
	local list = {}
	for r = 2, #rows do
		local rec = {}
		for k, name in header do
			rec[name] = rows[r][k] or ""
		end
		table.insert(list, rec)
	end
	return header, list
end

return Csv
