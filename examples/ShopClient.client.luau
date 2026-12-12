-- A tiny example of the kind of code DynLoc is for. Run the extractor on this folder:
--   lune run tools/extract -- examples --langs pt,es
local Players = game:GetService("Players")

local gui = Players.LocalPlayer:WaitForChild("PlayerGui"):WaitForChild("Shop")
local title: TextLabel = gui.Title
local status: TextLabel = gui.Status

title.Text = "SHOP" -- fixed: the engine's AutoLocalize translates it, nothing to do

local function onBought(itemName: string, price: number, left: number)
	-- built at run time: AutoLocalize cannot match it, DynLocClient translates it
	status.Text = "You bought " .. itemName .. " for $" .. price .. "!"
	task.wait(2)
	status.Text = string.format("%d coins left. Come back soon!", left)
end

local function onTooPoor(price: number)
	status.Text = `Not enough coins! You need {price} more.`
end

return { onBought = onBought, onTooPoor = onTooPoor }
