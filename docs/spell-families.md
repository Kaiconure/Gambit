# Spell families

Spell families let one action work across spell tiers. Family names are
case-insensitive. Use a plain name such as `Fire` or `Utsusemi: Ichi` to
select that exact spell.

| Prefix | What Gambit does |
| --- | --- |
| `best:Protect` | Picks the highest eligible Protect tier. If that spell is on cooldown, it waits for that tier. |
| `ready:Utsusemi` | Picks the highest eligible Utsusemi tier that is ready to cast now. |
| `family:Fire` | Supplies the full single-target Fire list to `expandSpellFamilies()` for filtering or ordering before selection. |

## Choose one spell

Put `best:` or `ready:` in `canUseSpell`, just as you would a spell name.
When the check succeeds, `useSpell` can cast the selected spell without
repeating its name. These two prefixes also work with `hasSpell`,
`spellRecast`, and an explicit spell argument to `useSpell`.

This action applies the highest eligible Protect tier. If Protect V is
eligible but on cooldown, the action waits even when Protect IV is ready.

```json
{
  "when": ["not hasEffect('Protect')", "canUseSpell('best:Protect')"],
  "commands": ["useSpell(me)"]
}
```

Use `ready:` when an available lower tier is useful. For example,
`canUseSpell('ready:Utsusemi')` can select Ni if San is on cooldown.

## Filter a whole family before choosing

Use `family:` with `expandSpellFamilies()` when a rule needs to evaluate
several tiers before choosing. This burst-style example limits the spell
to tier III or below:

```json
{
  "when": [
    "bt and bt.distance <= constants.spell_distance",
    "skillchaining('Fragmentation')",
    "canUseSpell(withMaxTier('III', expandSpellFamilies({'family:Thunder', 'family:Aero'})))"
  ],
  "commands": ["useSpell(bt)"]
}
```

Consecutive families are interleaved highest tier first, keeping the listed
family order within a tier. After the cap, this example tries Thunder III,
Aero III, Thunder II, Aero II, Thunder, then Aero. Explicit spell names stay
in order relative to family groups. The stock nuke and burst actions both
expand their lists before applying tier limits.

## Bard songs and the catalog

The Bard role also accepts `best:` and `ready:` in its song lists. Repeating
`best:Ballad` in a single list selects distinct tiers up to the configured
song cap for area songs. [Bard configuration](bard.md)

Families keep spell lines with different targeting separate. For example,
`Fire`, `Firaga`, and `Fira` are separate families, as are `Protect` and
`Protectra`. See the [spell-family catalog](../meta/spell-families.lua) for
supported names and their tier order.
