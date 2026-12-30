# Bard configuration

The base BRD entrypoint imports `gambit:roles/bardic`. Set `vars.bardic`
in your character or namespace action settings to customize the role.
Use `vars.bardic.enabled: false` to disable the stock role in the base
entrypoint. Idle singing follows `vars.idle_precondition`.

## Start with two area songs

List the spell names directly. The Bard checks their own songs to decide when
to sing. Nearby party members receive the area cast.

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

Profiles can overlap. For each recipient, Gambit combines the resolved songs
from matching profiles in configuration order, skips duplicate spell names,
and stops at the song limit (including Clarion Call). For example, Ballad for
`mages` and Sage Etude for `nukers` give a GEO both songs and a WHM only
Ballad. Put repeated `best:Ballad` entries in one profile to request separate
tiers. A targeted cast protects the other songs in that recipient's list.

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

## Optional Horde Lullaby

Horde Lullaby is off by default. To enable it, merge this block into the
BRD configuration for the namespace where you want crowd control.

```json
{
  "vars": {
    "bardic": {
      "horde_lullaby": {
        "enabled": true,
        "min_mobs": 2,
        "range": 15
      }
    }
  }
}
```

The Bard checks for at least `min_mobs` engaged enemies within `range` yalms
of the Bard. This includes the current battle target and sleeping enemies
that remain engaged. Unclaimed adds need evidence of party aggro, such as
targeting a party member or a tracked attack.

The Bard casts Horde Lullaby II if ready, otherwise Horde Lullaby I, on the
nearest awake add within both the configured radius and spell range. The
current battle target is excluded as a direct target but can still be inside
the area of effect. With no battle target, any eligible enemy can be selected.

This check runs before other Bard actions wherever the role is imported,
including idle and battle. It respects pending Pianissimo casts and leaves
the ordinary enemy song rotation unchanged.

## Enemy songs and Magic Finale

Enemy songs start from the first resolved `enemy_songs` entry on each new
battle target, even when you stay engaged. Put `best:LightningThrenody` first
to try it before Elegy and Requiem. The rotation advances on subsequent checks
against the same enemy. Party songs and Pianissimo keep their own rotations.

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

## Tracking songs and tiers

The `gambit:roles/bardic` import temporarily selects `bard_songs` on action
load. Set `vars.bardic.panel_tracking` to another tracking set name to use
your own layout, or to `false` to leave panel selection alone. Explicit
namespace and encounter layouts take priority. The role leaves saved panel
preferences intact. Manual selections take effect immediately and the role
default applies again on the next action load.

Use `gbt songs` for a snapshot or `gbt panel tracking -set bard_songs` for a
live party view beneath the compact summary. Switch back with
`gbt panel tracking -set default`. Observed song names use their element color.
Yellow marks inferred or unknown songs. Red takes precedence when 15 seconds
or less remain. The entire timer uses the panel's number color. A dash means
no songs are tracked.

* `Valor Minuet V 83s` means Gambit saw the spell land and matched a self timer.
* `Valor Minuet IV? ~83s` means Gambit inferred which Minuet survived. The
  tilde marks an estimated timer. A missing time means no timer is available.
* `Minuet ?` means the buff is present but the specific spell is unknown.

Gambit watches successful casts, including manual casts, even while automation
is paused. It matches self buffs by family and expiration. Party updates give
family counts. For a shared cast Gambit estimates party timers from the Bard's
own timer. For targeted casts it first looks for a measured duration for the
same caster and spell in the past 30 minutes. For the local Bard it separates
measurements by ranged instrument, base spell duration, Soul Voice, Marcato,
Troubadour and Clarion Call. Gear swaps at spell completion can affect estimates.

If no matching measurement exists, Miracle Cheer gives a starting estimate of
`~900s`, including for Pianissimo songs like Sage Etude. For other identified
instruments Gambit uses the median of the latest measurement per comparable
song from the same 30-minute window. These two fallback estimates are for
display only. They cannot trigger early refreshes or determine which song
will be replaced. If the timer runs out while the buff remains, the song
stays listed without a countdown.

For Pianissimo, cast order can independently identify an older shared song
when a newer requested song has only a display timer. This requires observed
casts by the local Bard with Miracle Cheer under the same duration conditions.
The oldest cast must have a measured timer, be outside the recipient's list,
and expire before the other timed songs. Ties, expired estimates and mixed
profiles leave the replacement uncertain.

A loss without enough evidence leaves the
surviving tier unknown. Buff updates determine when a song disappears.

For party Trusts, Gambit combines observed effects with individual successful
song casts. Two Minuets count twice even when the ordinary Trust tracker
records one Minuet status. A shared cast can supply the Bard's measured timer.
Without a player-style snapshot, Gambit uses observed removals and estimated
expiration, falling back to the base spell duration when necessary. A missed
overwrite can leave a song visible until its timer expires. An early removal
of one of two Minuets leaves the surviving tier unknown.

Settings reloads (`gbt r`) and namespace changes keep the history. Zoning,
changing jobs, logging out or reloading the addon clears it. Songs already
active when tracking begins can appear with unknown tiers.

### Defaults under `vars.bardic`

```json
{
  "tracking": {
    "enabled": true,
    "upgrade_tiers": true,
    "refresh_before_expiration": 15,
    "respect_existing_songs": true,
    "allow_uncertain_overwrites": false
  }
}
```

With March, Minuet V and Minuet IV active, changing the last selection to
Madrigal can put Minuet V at risk. At capacity, Gambit waits if the shortest
timer belongs to a requested song. If a manual swap leaves IV behind, the
role can restore V when a slot opens or IV is the safe replacement.
The same selection rules apply to a Pianissimo recipient using their own list.
Area decisions use the Bard's songs, so recipients with different timers
can still lose a different song. Set `max_songs` to the capacity you can maintain.

* Set `enabled` to false to use the original family counts for decisions.
  Observation continues for diagnostics.
* Disable `upgrade_tiers` to accept an existing lower tier when the requested
  family count is satisfied.
* Set `refresh_before_expiration` to zero to wait for expiration. Early
  refresh applies to observed songs cast by the local Bard with a known or
  estimated time remaining.
* `respect_existing_songs` protects a predicted replacement cast by another Bard.
* `allow_uncertain_overwrites` permits attempts when the victim or tier is
  unknown. This can displace a song you wanted to keep.

See [Bard action functions](functions.md#bard-songs) for custom conditions.
