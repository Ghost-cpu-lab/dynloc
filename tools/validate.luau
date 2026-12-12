--[[
	dynloc validate: check a translated localization CSV before you import it.

	lune run tools/validate -- strings.csv

	For every language column it reports: missing translations, placeholders that do not match the Source ({1}, {name}),
	rich-text tags that were changed, and lines whose number of line breaks differs. Exit code 1 when something is wrong.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")

local Csv = require("./lib/csv")
local Check = require("./lib/check")

local path: string? = nil
for _, a in process.args do
	if a ~= "--" then
		path = a
		break
	end
end
if not path then
	print("usage: lune run tools/validate -- strings.csv")
	process.exit(1)
end

local header, records = Csv.records(Csv.parse(fs.readFile(path :: string)))
local META = { Key = true, Source = true, Context = true, Example = true }
local langs = {}
for _, h in header do
	if not META[h] and h ~= "" then
		table.insert(langs, h)
	end
end

local errors = 0
local missing: { [string]: number } = {}
for rowIndex, rec in records do
	local source = rec.Source or ""
	if source == "" then
		continue
	end
	for _, l in langs do
		local t = rec[l] or ""
		if t == "" then
			missing[l] = (missing[l] or 0) + 1
		else
			for _, p in Check.translation(source, t) do
				errors += 1
				print(("row %d [%s] %s\n    source: %s\n    text:   %s"):format(rowIndex + 1, l, p, source, t))
			end
		end
	end
end

for _, l in langs do
	print(("%-8s %d/%d translated"):format(l, #records - (missing[l] or 0), #records))
end
if errors > 0 then
	print(("%d problem(s)"):format(errors))
	process.exit(1)
end
print("ok")
