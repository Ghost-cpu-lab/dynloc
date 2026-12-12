# dynloc

**Translate the text your Roblox scripts build at run time**, using the LocalizationTable you already have.

Roblox's automatic translation (`AutoLocalize`) only works when a label's whole `Text` is an exact entry in a
LocalizationTable. But games build most of their text while they run:

```lua
status.Text = "Placed " .. pet.Name .. " in your base! (+" .. income .. "/s)"
hint.Text   = string.format("Too far! Your %s reaches %d studs.", rod.Name, range)
toast(`Gift sent! @{user} got {item}.`)
```

None of these lines will ever match an exact entry, so players in other languages see them in English, even
when every word is in your table. **dynloc** fixes this:

1. **`tools/extract`** reads your place file (or a Rojo folder) and finds the player-facing text, **including the
   lines built with `..`, `string.format` and `` `interpolation` ``**, written as templates:
   `Placed {1} in your base! (+{2}/s)`. It writes a CSV ready for Roblox's localization import.
2. You (or your translators) fill the language columns. **`tools/validate`** catches broken placeholders, rich-text
   tags and line breaks before you import.
3. At run time **`DynLocClient`** watches your GUI, world GUIs and ProximityPrompts. Fixed lines are left to the
   engine; built lines are matched against the templates and rewritten in the player's language:

```
Placed Lil Cat in your base! (+$1.2K/s)
→ pt: Lil Cat colocado na sua base! (+$1.2K/s)
→ ru: Lil Cat размещён на твоей базе! (+$1.2K/с)
```

It came out of localizing a live Roblox fishing game into 18 languages, where about 190 of the ~900 lines are built
at run time.

## What it handles

| Case | Example |
| --- | --- |
| Templates with positional or named holes | `Not enough money! You need {1}` · `Gift to {name} from {sender}` (holes can move) |
| Arguments that are themselves translatable | `Too far! Your Bamboo Rod reaches 120 studs.` → the rod name is translated too |
| Rich text | `You can now cast into <font color="#7CFF96">Ice Zone</font>!` (whole-line template or run by run) |
| Multi-line labels | each line on its own |
| Known sentences inside bigger lines | `Captain: Tight lines, angler!` |
| Numbers, currency, names | `$1.5K/s`, `12.3 kg`, `Alex` are skipped quickly and left alone |
| Your own checks | fixed lines stay with the engine, so `if label.Text == "CAST!"` keeps working |
| Text you do not want translated | labels with `AutoLocalize = false` (player names, codes) are never touched |

Locale matching follows what Roblox does: a `pt` column serves `pt-br` and `pt-pt`, `es` serves `es-mx` and `es-es`,
`zh-tw`/`zh-hk` use `zh-hant` and the other Chinese locales use `zh-hans`. Players in the source language cost
nothing: the client script stops right away.

## Install

**Rojo:** copy `src/` into your project, or use the included `default.project.json`
(`ReplicatedStorage.DynLoc` + `StarterPlayer.StarterPlayerScripts.DynLocClient`).

**By hand:** create a ModuleScript `ReplicatedStorage.DynLoc` with `src/DynLoc.luau` and a LocalScript in
`StarterPlayerScripts` with `src/DynLocClient.client.luau`.

Your table must be a `LocalizationTable` under `LocalizationService`, named `GameText` (change it with the `TableName`
attribute on the client script).

## Workflow

You need [Lune](https://github.com/lune-org/lune) (0.11+) for the tools.

```sh
# 1. find the text (place file, model file or a folder of .luau files)
lune run tools/extract -- MyGame.rbxl --langs pt,es,fr --out strings.csv

# 2. translate the empty columns, then check them
lune run tools/validate -- strings.csv

# 3. Studio: select LocalizationService.GameText > Import CSV (or the Localization Tools plugin)
```

The extractor is a heuristic scanner, not a compiler. It keeps what looks like text and drops what looks like code
(service and instance names, asset ids, attribute keys, `warn`/`print`/`error` messages, comparisons such as
`label.Text == "CAST!"`). Read the CSV before you send it out; the `Example` column says where each line comes from.
On a real game with ~350 scripts it runs in about 15 seconds.

**Test another language in Studio:** set the attribute `DynLocOverride = "es"` on your Player (from the server). The
client then translates fixed lines too, because the engine keeps using your real locale.

## API (`ReplicatedStorage.DynLoc`)

Use it directly for text that is not in a GUI label (chat messages, notifications, your own UI library):

```lua
local DynLoc = require(ReplicatedStorage.DynLoc)
local entries = LocalizationService.GameText:GetEntries()
local column = DynLoc.columnFor(Players.LocalPlayer.LocaleId, DynLoc.columns(entries))
local tr = DynLoc.new(entries, column)

print(tr:translate("Placed Lil Cat in your base!")) --> "Lil Cat colocado na sua base!" (nil when nothing to change)
```

| Function | Returns |
| --- | --- |
| `DynLoc.new(entries, column, options?)` | a translator for one language column |
| `DynLoc.fromLocalizationTable(tbl, column)` | the same, from a `LocalizationTable` |
| `DynLoc.columns(entries)` | the language columns present |
| `DynLoc.columnFor(localeId, columns)` | the column for a Roblox locale, or `nil` |
| `tr:translate(text)` | the translation, or `nil` when nothing changes (cached) |
| `tr:exact(text)` | exact-entry lookup only |
| `tr:engineHandles(text)` | `true` when `AutoLocalize` already shows this line translated |
| `tr:stats()` | `{ column, exact, templates, fragments }` |

`DynLoc.luau` is pure Luau with no Roblox services, so it also runs in Lune; the test suite uses that.

## Writing templates

- Holes are `{1}`, `{2}`… or named `{name}`. The translation may reorder them.
- A template needs real words next to its holes. `x{1}` or `{1}!` are ignored, because they would match anything.
- Two holes side by side (`{1}{2}`) cannot be split reliably and are ignored. The extractor merges them into one.
- Keep rich-text tags exactly as they are in the source; `validate` checks this.
- Very short lines are not used as "known sentences inside a bigger line" (12 characters minimum), to avoid
  replacing words inside other words.

## Development

```sh
lune run tests/run                               # 37 tests
luau-analyze --mode=strict src/DynLoc.luau       # type check
```

CI runs both on every push.

## Português

**dynloc** traduz o texto que os scripts do seu jogo Roblox montam na hora (com `..`, `string.format` ou crases),
coisa que a tradução automática do Roblox não faz. A ferramenta `extract` acha todos os textos do jogo (inclusive os
montados, como modelos `Você precisa de {1}`), a `validate` confere as traduções, e o `DynLocClient` mostra tudo na
língua do jogador. Licença MIT.

## License

[MIT](LICENSE)
