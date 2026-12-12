local Extract = require("../tools/lib/extract")
local lexer = require("../tools/lib/lexer")

local function sources(src: string): { [string]: string }
	local map = {}
	for _, f in Extract.fromSource(src, "test") do
		map[f.source] = f.kind
	end
	return map
end

return function(T)
	T.describe("lexer", function()
		T.it("decodes strings and drops comments", function()
			local toks = lexer.tokenize([==[
				-- a comment "not a string"
				local a = "hi\n" .. 'x\'y' --[[ block
				comment ]] .. [[long
string]]
			]==])
			local strings = {}
			for _, t in toks do
				if t.kind == "string" then
					table.insert(strings, t.value)
				end
			end
			T.eq(#strings, 3)
			T.eq(strings[1], "hi\n")
			T.eq(strings[2], "x'y")
			T.eq(strings[3], "long\nstring")
		end)
		T.it("interpolated strings keep their pieces", function()
			local toks = lexer.tokenize("local s = `Hello {name}, you have {n + 1} fish`")
			local t = toks[4]
			T.eq(t.kind, "interp")
			T.eq(#(t.parts :: { string }), 3)
		end)
	end)

	T.describe("extract", function()
		T.it("concatenation chains become templates", function()
			local m = sources([[label.Text = "Placed " .. pet.Name .. " in your base! (+" .. fmt(income * 2) .. "/s)"]])
			T.eq(m["Placed {1} in your base! (+{2}/s)"], "concat")
		end)
		T.it("string.format and :format", function()
			local m = sources([[
				a.Text = string.format("Lv.%d (+%s/rep) • %s", lv, gain, name)
				b.Text = ("Next update in %d:%02d"):format(m, s)
				c.Text = string.format("%.1f%%", pct)
			]])
			T.eq(m["Lv.{1} (+{2}/rep) • {3}"], "format")
			T.eq(m["Next update in {1}:{2}"], "format")
			T.eq(m["{1}%"], nil) -- no words
		end)
		T.it("interpolated strings", function()
			local m = sources("toast(`Gift sent! @{user} got {item}.`)")
			T.eq(m["Gift sent! @{1} got {2}."], "interp")
		end)
		T.it("plain literals that look like text", function()
			local m = sources([[
				title.Text = "SHOP"
				hint.Text = "Waiting for a bite..."
				local f = Instance.new("Frame")
				local p = game:GetService("Players")
				local x = obj:FindFirstChild("Some Child")
				local img = "rbxassetid://12345"
				local id = "player_data"
				if label.Text == "CAST!" then end
			]])
			T.eq(m["SHOP"], "literal")
			T.eq(m["Waiting for a bite..."], "literal")
			T.eq(m["Frame"], nil)
			T.eq(m["Players"], nil)
			T.eq(m["Some Child"], nil)
			T.eq(m["rbxassetid://12345"], nil)
			T.eq(m["player_data"], nil)
			T.eq(m["CAST!"], nil)
		end)
		T.it("pieces of a chain are not reported twice", function()
			local m = sources([[x.Text = "You need " .. price .. " more coins!"]])
			T.eq(m["You need {1} more coins!"], "concat")
			T.eq(m["You need "], nil)
			T.eq(m[" more coins!"], nil)
		end)
		T.it("chains inside calls inside chains", function()
			local m = sources([[x.Text = "Hello " .. f("Level " .. n) .. " friend"]])
			T.eq(m["Hello {1} friend"], "concat")
			T.eq(m["Level {1}"], "concat")
		end)
		T.it("code-like chains are ignored", function()
			local m = sources([[
				local a = "rbxassetid://" .. id
				local b = "Player_" .. userId
				local c = "$" .. amount
			]])
			T.eq(next(m), nil)
		end)
		T.it("developer messages are skipped", function()
			local m = sources([[
				warn("[Shop] could not load " .. name .. " for this player")
				error(`Bad value for {key}: expected a number`)
				print(string.format("Loaded %d items in %s", n, t))
				hint.Text = "Load your items, " .. name .. "!"
			]])
			T.eq(m["[Shop] could not load {1} for this player"], nil)
			T.eq(m["Bad value for {1}: expected a number"], nil)
			T.eq(m["Loaded {1} items in {2}"], nil)
			T.eq(m["Load your items, {1}!"], "concat")
		end)
		T.it("side-by-side holes merge into one", function()
			local m = sources([[x.Text = a .. b .. " is ready!"]])
			T.eq(m["{1} is ready!"], "concat")
		end)
	end)
end
