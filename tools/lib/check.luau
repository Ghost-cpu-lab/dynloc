--!strict
-- Checks one translation against its source: same placeholders, same rich-text tags, same line count.

local Check = {}

local function sortedMatches(s: string, pattern: string): { string }
	local list = {}
	for m in string.gmatch(s, pattern) do
		table.insert(list, m)
	end
	table.sort(list)
	return list
end

local function sameList(a: { string }, b: { string }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

--[[ Returns a list of problems (empty = fine). ]]
function Check.translation(source: string, translated: string): { string }
	local problems = {}
	if translated == "" then
		return problems -- missing translations are reported separately
	end
	local ph1, ph2 = sortedMatches(source, "{[%w_]+}"), sortedMatches(translated, "{[%w_]+}")
	if not sameList(ph1, ph2) then
		table.insert(problems, ("placeholders %s vs %s"):format(table.concat(ph1, " "), table.concat(ph2, " ")))
	end
	local tg1, tg2 = sortedMatches(source, "<[^>]+>"), sortedMatches(translated, "<[^>]+>")
	if not sameList(tg1, tg2) then
		table.insert(problems, "rich-text tags differ")
	end
	local _, nl1 = string.gsub(source, "\n", "")
	local _, nl2 = string.gsub(translated, "\n", "")
	if nl1 ~= nl2 then
		table.insert(problems, ("line breaks %d vs %d"):format(nl1, nl2))
	end
	return problems
end

return Check
