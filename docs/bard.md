# Bard configuration

The base BRD entrypoint imports `gambit:roles/bardic`. Set `vars.bardic`
in your character or namespace action settings to customize the role.
Use `vars.bardic.enabled: false` to disable the stock role in the base
entrypoint. Idle singing follows `vars.idle_precondition`.

## Start with two area songs

List the spell names directly. The Bard checks their own buffs and refreshes
a song when its effect is missing. Nearby party members receive the area cast.

```json
{
  "vars": {
    "bardic": {
      "songs": ["Victory March", "Valor Minuet V"]
    }
  }
}
```

For a three-song setup, set `max_songs` to `3` and list three spell names.


## Pianissimo Ballad for mages

This profile sings Ballad to in-range mages missing the effect. The Bard
maintains their own Ballad through the area-song list.

```json
{
  "vars": {
    "bardic": {
      "pianissimo": [
        {
          "targets": ["mages"],
          "songs": ["Mage's Ballad III"]
        }
      ]
    }
  }
}
```

`vars.bardic.pianissimo_fill_missing` is an optional experiment that defaults
to false. When enabled, the Bard can use Pianissimo to fill missing area songs
on unassigned party members after the living recipients of configured profiles
have their assigned effects.

The standard Bard import waits until the Bard has all configured area-song
effects before starting Pianissimo. If an area song expires or is removed from
the Bard, it takes priority over new Pianissimo casts. A Pianissimo buff that is
already active can be spent on an eligible recipient before area singing resumes.
After the area songs are restored, the Bard checks the explicit profiles and
then fills missing area songs on unassigned members if catch-up is enabled.

## Enemy songs and Magic Finale

This example adds Carnage Elegy and Foe Requiem VII to the Bard's enemy songs.

```json
{
  "vars": {
    "bardic": {
      "enemy_songs": [
        "Carnage Elegy",
        "Foe Requiem VII"
      ]
    },
    "use_dispel": {
      "buffs": ["Protect", "Shell"],
      "by_jobs": {
        "BRD": ["Magic Finale"]
      }
    }
  }
}
```

Magic Finale uses the shared `debuffs/use-dispel` import. The example
limits BRD to Finale for the specified effects. Note that you do NOT
need the `by_jobs` value specified; by default, BRD prioritizes
`Finale` followed by `Dispel` (if available). This sample just shows
how you can modify the list of spells to use.

## Advanced: ranked song choices

Use a named spell family to let Gambit choose the tier. For example,
`"songs": ["best:Ballad", "best:Ballad", "best:Minuet"]` picks up to two
distinct Ballads and a Minuet when the area cap is three. `best:` keeps
the selected tier while it is on cooldown. `ready:` considers only spells
that are currently castable. Family names are case-insensitive.

The `gambit:roles/bardic` import accepts either a spell name or an ordered list
of alternatives in each entry of these settings:

| Setting | Purpose |
| --- | --- |
| `vars.bardic.songs` | Area songs the Bard maintains based on their own buffs. |
| `vars.bardic.pianissimo[].songs` | Songs maintained on the recipients of each Pianissimo profile. |
| `vars.bardic.enemy_songs` | Debuff songs cast on enemies. |

Gambit reads entries in order and picks the first spell in each entry that
passes `hasSpell` and has yet to be selected for that list. If no candidate
qualifies, Gambit skips that entry. The cast still requires the selected
spell to be ready, so a recast timer does not trigger a lower-tier choice.
The area list is capped at `vars.bardic.max_songs` selected songs, which
defaults to two. Active Clarion Call adds one slot. Pianissimo and enemy
lists are resolved separately and do not use the area cap.

This configuration selects the best two distinct Ballads and the best
available Minuet from the listed tiers. If only one Ballad is available,
Minuet can still be selected.

```json
{
  "vars": {
    "bardic": {
      "max_songs": 3,
      "songs": [
        ["Mage's Ballad III", "Mage's Ballad II", "Mage's Ballad"],
        ["Mage's Ballad III", "Mage's Ballad II", "Mage's Ballad"],
        ["Valor Minuet V", "Valor Minuet IV"]
      ]
    }
  }
}
```

Buff maintenance counts the effects of the selected songs. Two active Ballad
effects satisfy two selected Ballads regardless of tier. The
`vars.bardic.pianissimo_sample` variable shows the profile format. Copy an
example profile into `vars.bardic.pianissimo` to use it.
