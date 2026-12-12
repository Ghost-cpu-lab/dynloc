local DynLoc = require("../src/DynLoc")

local function e(source: string, pt: string, es: string?)
	return { Key = "", Source = source, Context = "", Example = "", Values = { pt = pt, es = es } }
end

local ENTRIES = {
	e("SHOP", "LOJA", "TIENDA"),
	e("Waiting for a bite...", "Esperando uma mordida...", "Esperando una picada..."),
	e("Placed {1} in your base! (+{2}/s)", "{1} colocado na sua base! (+{2}/s)", "¡{1} colocado en tu base! (+{2}/s)"),
	e("Placed {1} in your base!", "{1} colocado na sua base!"),
	e("Not enough money! You need {1}", "Dinheiro insuficiente! Você precisa de {1}"),
	e("Too far! Your {1} reaches {2} studs.", "Longe demais! Sua {1} alcança {2} studs."),
	e("Bamboo Rod", "Vara de Bambu"),
	e("Ice Zone", "Zona Gelo"),
	e("Waiting for a bite... ({1})", "Esperando uma mordida... ({1})"),
	e("Desert Zone", "Zona Deserto"),
	e("You can now cast into <font color=\"#7CFF96\">{1}</font>!", "Agora você pode lançar em <font color=\"#7CFF96\">{1}</font>!"),
	e("Hello world", "Olá mundo"),
	e("No pets yet.\nPress Equip best!", "Nenhum pet ainda.\nAperte Equipar melhores!"),
	e("Equip best", "Equipar melhores"),
	e("NEXT: {1}", "PRÓXIMO: {1}"),
	e("JUNGLE", "SELVA"),
	e("{1} unlocked!", "{1} desbloqueado!"),
	e("Gift to {name} from {sender}", "Presente de {sender} para {name}"),
	e("x{1}", "x{1}"), -- no words around the hole: must never become a template
	e("Ahoy, angler! I'm {1}. Need a hand?", "Ahoy, pescador! Eu sou o {1}. Precisa de ajuda?"),
	e("Tight lines, angler! Come back any time.", "Boa pescaria, pescador! Volte quando quiser."),
}

return function(T)
	local pt = DynLoc.new(ENTRIES, "pt")

	T.describe("translate", function()
		T.it("exact lines", function()
			T.eq(pt:translate("SHOP"), "LOJA")
			T.eq(pt:exact("SHOP"), "LOJA")
		end)
		T.it("templates", function()
			T.eq(pt:translate("Placed Lil Cat in your base! (+$1.2K/s)"), "Lil Cat colocado na sua base! (+$1.2K/s)")
			T.eq(pt:translate("Not enough money! You need $3.5K"), "Dinheiro insuficiente! Você precisa de $3.5K")
		end)
		T.it("the most specific template wins", function()
			T.eq(pt:translate("Placed Lil Cat in your base!"), "Lil Cat colocado na sua base!")
		end)
		T.it("arguments are translated too", function()
			T.eq(pt:translate("Too far! Your Bamboo Rod reaches 120 studs."), "Longe demais! Sua Vara de Bambu alcança 120 studs.")
			T.eq(pt:translate("Waiting for a bite... (Desert Zone)"), "Esperando uma mordida... (Zona Deserto)")
			T.eq(pt:translate("NEXT: JUNGLE"), "PRÓXIMO: SELVA")
		end)
		T.it("named placeholders can be reordered", function()
			T.eq(pt:translate("Gift to Ana from Bo"), "Presente de Bo para Ana")
		end)
		T.it("rich text template", function()
			T.eq(
				pt:translate('You can now cast into <font color="#7CFF96">Ice Zone</font>!'),
				'Agora você pode lançar em <font color="#7CFF96">Zona Gelo</font>!'
			)
		end)
		T.it("rich text runs", function()
			T.eq(pt:translate('<b>SHOP</b> <font color="#fff">Hello world</font>'), '<b>LOJA</b> <font color="#fff">Olá mundo</font>')
		end)
		T.it("multi-line", function()
			T.eq(pt:translate("No pets yet.\nPress Equip best!"), "Nenhum pet ainda.\nAperte Equipar melhores!")
			T.eq(pt:translate("SHOP\nEquip best"), "LOJA\nEquipar melhores")
		end)
		T.it("known sentences inside a bigger line", function()
			T.eq(pt:translate("Captain: Tight lines, angler! Come back any time."), "Captain: Boa pescaria, pescador! Volte quando quiser.")
		end)
		T.it("names inside templates stay as they are", function()
			T.eq(pt:translate("Ahoy, angler! I'm Captain Polvo. Need a hand?"), "Ahoy, pescador! Eu sou o Captain Polvo. Precisa de ajuda?")
		end)
		T.it("numbers and unknown text are left alone", function()
			T.eq(pt:translate("$1.5K/s"), nil)
			T.eq(pt:translate("12.3 kg"), nil)
			T.eq(pt:translate("x12"), nil)
			T.eq(pt:translate("Alex"), nil)
			T.eq(pt:translate(""), nil)
		end)
		T.it("results are cached and stable", function()
			for _ = 1, 3 do
				T.eq(pt:translate("Lil Cat unlocked!"), "Lil Cat desbloqueado!")
			end
		end)
		T.it("missing column translates nothing", function()
			local es = DynLoc.new(ENTRIES, "es")
			T.eq(es:translate("Placed Lil Cat in your base!"), nil) -- no es value for that entry
			T.eq(es:translate("SHOP"), "TIENDA")
			local none = DynLoc.new(ENTRIES, nil)
			T.eq(none:translate("SHOP"), nil)
		end)
		T.it("engineHandles", function()
			T.truthy(pt:engineHandles("SHOP"))
			T.truthy(not pt:engineHandles("Placed Lil Cat in your base!"))
		end)
		T.it("stats", function()
			local s = pt:stats()
			T.eq(s.column, "pt")
			T.truthy(s.templates >= 9, "templates " .. s.templates)
		end)
		T.it("pattern characters in text do not break matching", function()
			local t = DynLoc.new({ e("100% sure? [{1}]", "100% certo? [{1}]") }, "pt")
			T.eq(t:translate("100% sure? [yes]"), "100% certo? [yes]")
			local f = DynLoc.new({ e("Costs 50% more (wow)", "Custa 50% mais (uau)") }, "pt")
			T.eq(f:translate("Note: Costs 50% more (wow)"), "Note: Custa 50% mais (uau)")
		end)
	end)

	T.describe("columnFor", function()
		local cols = { "es", "pt", "zh-hans", "zh-hant", "fr-ca" }
		T.it("language fallback", function()
			T.eq(DynLoc.columnFor("pt-br", cols), "pt")
			T.eq(DynLoc.columnFor("es-mx", cols), "es")
		end)
		T.it("exact column first", function()
			T.eq(DynLoc.columnFor("fr-ca", cols), "fr-ca")
			T.eq(DynLoc.columnFor("fr-fr", cols), "fr-ca")
		end)
		T.it("chinese scripts", function()
			T.eq(DynLoc.columnFor("zh-cn", cols), "zh-hans")
			T.eq(DynLoc.columnFor("zh-tw", cols), "zh-hant")
			T.eq(DynLoc.columnFor("zh-hk", cols), "zh-hant")
		end)
		T.it("no column", function()
			T.eq(DynLoc.columnFor("en-us", cols), nil)
			T.eq(DynLoc.columnFor(nil, cols), nil)
		end)
		T.it("columns() lists every language", function()
			local c = DynLoc.columns(ENTRIES)
			T.eq(table.concat(c, ","), "es,pt")
		end)
	end)
end
