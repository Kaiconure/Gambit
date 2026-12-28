# Extending the base namespace: cheatsheet

This guide targets this repository's `settings/namespaces/_base` configuration. Examples
use a new namespace named `my-event`; substitute your own name. Commands use the
Windower console form; prefix them with `//` in game chat.

## Contents

- [Create and select a namespace](#create-and-select-a-namespace)
- [Choose where a change belongs](#choose-where-a-change-belongs)
- [Understand inheritance and precedence](#understand-inheritance-and-precedence)
- [Set variables and clear defaults](#set-variables-and-clear-defaults)
- [Extend actions through slots](#extend-actions-through-slots)
- [Order contributions and keep sequences together](#order-contributions-and-keep-sequences-together)
- [Replace, disable, or provide fallback contributions](#replace-disable-or-provide-fallback-contributions)
- [Guard imports and isolate variables](#guard-imports-and-isolate-variables)
- [Select characters and targets](#select-characters-and-targets)
- [Configure positioning and camp behavior](#configure-positioning-and-camp-behavior)
- [Configure weapon skills and skillchains](#configure-weapon-skills-and-skillchains)
- [Initialize and expose reusable functions](#initialize-and-expose-reusable-functions)
- [Test and troubleshoot](#test-and-troubleshoot)
- [Existing namespaces to learn from](#existing-namespaces-to-learn-from)

## Create and select a namespace

```text
gbt ns -set my-event -force -parent base
gbt ns
gbt ns -list
```

This creates the namespace, records its parent, and selects it. `base` resolves to
the physical `_base` directory. Base is abstract: inherit it rather than select
it directly. Existing `.nsconfig` files are preserved and must agree with the
requested parent.

Minimal `settings/namespaces/my-event/.nsconfig`:

```json
{
  "inherits_from": "base",
  "description": ["My event setup", "Expected party: PLD, WAR, COR, WHM"]
}
```

Descriptions appear after successful loading. `"abstract": true` creates a shared
parent that cannot be selected directly. `"inheritable": false` prevents use as
a parent. Existing namespaces are inheritable by default.

Folder nesting does not establish inheritance. A child such as `my-event/boss`
needs `"inherits_from": "my-event"` explicitly; parent names are relative to the
namespace root. Cycles are invalid. Logical `sortie/leshonn`, for example, can
resolve through underscore-prefixed directories.

## Choose where a change belongs

Paths below are relative to `settings/namespaces/my-event/`.

| Change | File |
|---|---|
| Shared variables and contributions | `actions/lib/common/common.json` |
| One job's variables/contributions | `actions/lib/common/whm.json` |
| A job group's variables/contributions | `actions/lib/common/(mages).json` |
| Everyone outside that group | `actions/lib/common/(~mages).json` |
| Current party leader | `actions/lib/common/(leader).json` |
| Reusable action block | `actions/lib/my-event-buffs.json` |
| Entire job action entrypoint | `actions/whm.json` |
| One character's shared overrides | `players/Carbonite/actions/lib/common/common.json` |
| One character's job overrides | `players/Carbonite/actions/lib/common/pld.json` |
| Explicit namespace main configuration | `players/Carbonite/main.json` |

Start with common variables and contributions. Copying a job entrypoint creates
a full replacement and stops that file from following future parent updates.
Library files outside automatic common locations must be imported to run.

Character `main.json` preferences normally save to `settings/<name>/main.json`.
An existing namespace `main.json` still wins during loading, but automatic saves
do not create or update namespace overrides. `settings/settings.old` is an archive
for reference, not an automatic import location.

## Understand inheritance and precedence

Ordinary files use first-match lookup: selected namespace, its explicit parent
chain, then global settings and shipped fallbacks as applicable. Character files
precede shared files within a namespace. Matching files are not merged wholesale.

Automatic common imports are additive. Base and inherited common files still
contribute when the child has its own common file. Within the same scope, ordinary
variable conflicts favor:

```text
exact job > positive group > inverse group > general defaults
```

Thus PLD's `pld.json` beats `(melee).json`, which beats `(~mages).json`. Namespace
proximity and character scope still matter, and explicit variable priorities can
override ordinary load ordering. At equal rank, the first loaded value wins;
do not rely on competing overlapping groups to express a critical override.

Entrypoints use job/subjob, job, positive groups, inverse groups, then `(all)`.
A positive entrypoint in a parent beats an inverse entrypoint in a child.
Important `(!mages).json` / `(!all).json` entrypoints have special inheritance
cutoff behavior; they are not common-file contribution replacements.

Explicit import paths:

| Reference | Search |
|---|---|
| `"my-event-buffs"` | Normal library search through the active hierarchy |
| `"$(PlayerLib)/my-event-buffs"` | Character library scope |
| `"$(SettingsLib)/my-event-buffs"` | Shared settings library scope |
| `"$(GlobalLib)/my-event-buffs"` | Shipped `actions/lib` directly |
| `"gambit:my-event-buffs"` | Shipped `actions/lib` directly, with stock-only resolution propagated through nested imports |

## Set variables and clear defaults

A child common file can change behavior without replacing any actions:

```json
{
  "vars": {
    "ws": {
      "all_out_melee": { "disabled": false, "allow_cleave": false },
      "ws_finisher": { "disabled": true }
    },
    "dynamic_engagement": { "model": "frontline" }
  }
}
```

| Definition | Meaning |
|---|---|
| `"name": value` | Ordinary definition |
| `"!name": value` | High-priority definition |
| `"^name": value` | Fallback default |
| `"name": "$array.empty"` | Explicit empty table/list |
| `"name": "$object.null"` | Explicit clearing to nil |

Objects merge recursively; arrays are whole values. Prefixes are stripped from
runtime names. A prefixed object supplies its priority to descendants unless a
nested prefix overrides it. Ordinary JSON `null` is removed by parsing; `{}`
does not erase inherited children. Use explicit clearing markers, optionally
with `!`, when clearing is the intent.

Runtime helpers include `getVar`, `setVar`, `getOriginalVar`, and `resetVar`.
Original values are the latest loaded values before loading actions execute.

## Extend actions through slots

Inspect the selected configuration first:

```text
gbt slots
gbt slots -t battle
```

The listing groups slots by action type and preserves their placement order.
Repeated names appear at their first occurrence; fallback alternatives are also
listed. A listed slot is an insertion opportunity, not a guarantee of execution.

Every executable section automatically exposes:

```text
<type>-setup
<type>-priority
ordinary actions
<type>-fallback
```

Types: `loading`, `battle`, `idle_battle`, `pull`, `idle`, `resting`, `event`,
`dead`, `mounted`. An explicit placement of the same hook retains its position.
Other hooks such as `ws-main`, `priority-buffs`, and
`normal-debuffs` depend on the loaded entrypoint: check the listing.

The shared `_base/actions/lib/common/common.json` supplies three idle imports
for every entry point that inherits it. Avoid repeating them in job files.

| Slot | Priority | Import |
| --- | --- | --- |
| `idle-setup` | High | `configuration` |
| `idle-setup` | Low | `use-xp-cp-rings` |
| `idle-fallback` | Normal | `common-consumables` |

The loader moves the configuration command to `loading` because it has
`on_load` enabled. Normal setup actions precede ring checks. Using a ring
includes a seven-second wait before later idle actions can run, including
`idle-priority` and job-specific cures. Replacing `!idle-setup` can remove
both shared setup imports and other inherited setup work.

The `_base` namespace disables XP, CP, and Emporox's rings by default.
`battle` enables them for its branch, including `battle/cleave`. To opt in
elsewhere, set `"use_xp_cp_rings": { "disabled": false }` under `vars`.
Set `disabled` to `true` to opt out in a battle descendant. Standalone
imports outside the `_base` hierarchy remain enabled by default.

All base job entry points expose `normal-engagement` in both pull and battle,
at their original positioning location. Both are plain placeholders. The shared
`_base/actions/lib/common/common.json` defines the `normal-engagement`
contribution importing `dynamic-engagement`, honoring
`vars.dynamic_engagement.model` (`member` selects member positioning; other
values select frontline positioning).

`_base/actions/lib/common/(melee).json` imports `tank-alignment` in its general
`imports` section. Matching melee jobs, including PLD and WAR, therefore register
the tank setup contributions once, independently of movement-slot placement.
There are no separate pull, battle, or idle tank-alignment imports in the entry
points. Clearing the movement slot retains this shared setup behavior. Libraries
that register setup contributions can also be imported from a contribution,
subject to dependency-cycle validation.

To disable normal engagement in both pull and battle from a derived common file:

```json
{
  "contributions": [
    {
      "slot": "!normal-engagement",
      "actions": []
    }
  ]
}
```

Replace the empty array with `[{"import": "my-engagement"}]` to supply a custom
movement library. A plain `normal-engagement` contribution adds actions instead
of replacing the default. Contributions apply at both occurrences; use action
preconditions if custom behavior should differ between pull and battle. This
slot does not disable idle following or explicit positioning calls elsewhere.

Add behavior in the child's common file:

```json
{
  "contributions": [
    {
      "slot": "battle-priority",
      "actions": [
        { "import": "heals/remove-doom" }
      ]
    }
  ]
}
```

Normal contributions accumulate with inherited contributions. Normal action-cycle
rules still apply: an earlier eligible action takes the cycle, so recurring
priority work can starve later actions. Setup/fallback names do not automatically
provide once-only behavior or guaranteed execution.

## Order contributions and keep sequences together

```json
{
  "contributions": [
    {
      "slot": "battle-priority",
      "actions": [
        { "priority": "high", "import": "my-event-buffs" },
        { "priority": 0, "import": "heals/remove-doom" }
      ]
    }
  ]
}
```

| Alias | Numeric value |
|---|---:|
| `highest` | -1000 |
| `high` | -100 |
| `normal` | 0 |
| `low` | 100 |
| `lowest` | 1000 |

Any finite numeric priority is allowed. Lower runs first within the slot. Omitted
priority means 0, not the preceding entry's priority. Ties preserve existing file
precedence and declaration order. Replacement/fallback selection happens first.
Priority never moves an action across slot boundaries.

Put an ordered sequence in a library's `actions` array and assign priority to
its contribution import: its expanded block stays together. Priority fields on
ordinary actions inside that library do not independently reorder the block.
Base's current `battle-priority` import is an example of this pattern.

## Replace, disable, or provide fallback contributions

| Contribution key | Behavior |
|---|---|
| `"ws-main"` | Add to inherited contributions |
| `"!ws-main"` | Keep this and closer contributions; discard lower-precedence ones |
| `"^ws-main"` | Use only if no explicit definition exists; closest fallback wins |

Disable inherited slot behavior with an empty replacement:

```json
{
  "contributions": [
    {
      "slot": "!ws-main",
      "optional": true,
      "actions": []
    }
  ]
}
```

`optional` suppresses missing-slot warnings; it does not disable an action.
For shared files targeting a common hook on selected jobs:

```json
{
  "contributions": [
    {
      "slot": "black-magic-burst",
      "for": ["GEO", "BLM"],
      "actions": [{ "import": "nukes/black-magic-burst" }]
    }
  ]
}
```

`for` controls participation, including replacements and fallbacks.
`nuker` and `healer` follow SCH Arts, and `leader` follows party leadership.
A `precondition` only gates execution. Use `required_for` to adjust load-time
warnings. See [conditional replacements](action-slots.md#conditional-replacements).

Contribution names prefixed with `^` are defaults. A slot placeholder containing
a nested array is a different mechanism: ordered alternative names, selecting
the first name with a participating contribution. See the detailed slot reference before editing
entrypoint placeholders. Contributions can import libraries that define further
contributions to existing slots, including earlier setup slots. Self-references,
indirect contribution cycles, and recursive file imports are rejected.
Contributions can also contain slots or import libraries that declare slots.
Wrap an import in a slot's `actions` array to make the whole branch replaceable;
clearing the outer slot removes its nested hooks and imports. Nested slots retain
global names, so their contributions still apply at other surviving occurrences.

## Guard imports and isolate variables

```json
{
  "contributions": [
    {
      "slot": "battle-priority",
      "actions": [
        {
          "import": "heals/remove-silence",
          "precondition": ["me.main_job == 'WHM' or me.main_job == 'RDM'"]
        }
      ]
    }
  ]
}
```

Import preconditions accumulate through nesting for imported actions, including
named actions that can be called manually. Entries declared under `functions`
use their own `precondition` and `when`. Variable definitions are loaded before
runtime conditions are checked. Use job common files when you need job-specific
defaults.

`with_vars` provides an isolated variable override for an imported branch:

```json
{
  "import": "buffs/haste-cycle",
  "with_vars": { "haste_cycle": { "targets": ["me"] } }
}
```

Branches inherit their variable scopes. Use this when importing a reusable
library more than once with different settings instead of mutating shared vars.

## Select characters and targets

| Selector | Meaning |
|---|---|
| `"PLD"`, `"WAR"` | Current main job |
| `"melee"`, `"mages"`, `"ranged"` | Defined job groups, which can overlap |
| `"leader"` | Party leader |
| `"Carbonite"` | Named character |
| `"^mages"` | Mages excluding self, not non-mages |
| `["*", "~mages"]` | Everyone except mages in supported target lists |

Other groups include `melee_dps`, `healer`, `nuker`, `support`, and `tank`, with
plural aliases for mage/healer/nuker/tank. Group definitions are in
`lib/target-selectors.lua`; do not assume melee, ranged, and mages are complements.

Filename `(~mages).json` applies to main jobs outside that group. Filename
`(^mages).json` is not supported. Inverse leader filenames are not supported.
Filename selection occurs at load time; it is not a live target filter.
Actions contributed by healer and nuker common files also check their
[current role](actions.md#role-based-common-files) each pass. Use
`"implicit_role": false` in a file to manage its eligibility yourself.

## Configure Scholar and party healing

The base WHM, SCH and RDM entries use the [primary healer](functions.md#primary-healer-and-scholar-arts)
for main cures and Regen. Other active healers use the backup sequence.
SCH under Dark Arts or without a stance keeps emergency cures available
through the job entry point. Setting
`setup.use_main_cure` to true forces that character's main cures without
changing the party selection. RDM's `setup.healer_priority` controls whether
backup cures run early or late in battle. Default Regen targets are
`["primary_tank", "me"]`.

SCH defaults to Light Arts with Addendum: White. To switch to Dark Arts and
Addendum: Black, put this in a child namespace's `actions/lib/common/sch.json`.

```json
{
  "vars": {
    "keep_arts": {
      "arts": "Dark",
      "addendum": true
    }
  }
}
```

The stock `buffs/keep-arts` import accepts `Light`, `Light Arts`, `Dark`
and `Dark Arts` case insensitively. It waits for the chosen stance before
using the matching Addendum. Set `addendum` to false to conserve charges
or `disabled` to true for manual control. Neither option cancels active buffs.
Maintenance runs in battle and when idle preparation is permitted.

The base SCH loads `buffs/keep-storm` in `priority-buffs` and assigns Light
to WHMs. The stock import alone has no assignments. In `battle/cleave`,
SCH uses Light Arts with Addendum: White, gives Light to self and WHM,
Fire to melee and Thunder to BLM and GEO. Child arrays
replace inherited arrays, so the namespace repeats the WHM rule under `vars`.

```json
{
  "idle_precondition": ["isBattleZone()"],
  "keep_arts": { "arts": "Light", "addendum": true },
  "keep_storm": {
    "element": "Thunder",
    "targets": ["BLM", "GEO"],
    "assignments": [
      { "element": "Light", "targets": ["me", "WHM"] },
      { "element": "Fire", "targets": ["melee"] }
    ]
  }
}
```

In `battle/cleave`, WHM, SCH and RDM load `heals/raise-party`. Only the
current primary healer offers Raise. The healer must be idle with no target,
at least 25% MP, no detected aggro within 30 yalms and no living participant
below 75% HP. The import tries Arise, Raise III, Raise II and Raise in that
order for a defeated player in the party within 20 yalms. After a successful
cast, that caster waits five minutes before offering again to the same
defeated player. The player still needs to accept. Set `raise_party.disabled`
to true to disable offers, or adjust `raise_party.min_mpp` and
`raise_party.spells` in an action variables file.

The frog route in this namespace waits at camp until every party slot is
accounted for by a living participant in spell range with at least 75% HP
and no detected Weakness. The primary healer needs at least 25% MP and
the runner must detect no aggro within 30 yalms. These checks are under
`waypoints_ex.data.reisenjima_frog_cleave_main.departure_precondition`
in the cleave common settings. Removing a member from the party also
removes them from these checks.

In `battle/cleave`, backup SCH maintains Regen V on the primary tank.
WHM sets `regen_cycle.defer_tank_to_sch` to true to skip just that target
while a level 99 SCH in Light Arts or Addendum: White is alive and in
WHM's spell range. This assumes SCH has learned Regen V and can reach
the tank. Existing Regen wears off before the cycle casts again.

The first matching assignment wins, even if its Storm is active or on
cooldown. Put named exceptions before job rules. The top-level element
applies only to remaining members in the top-level targets. For self
only, set `targets` to `["me"]` and `assignments` to `"$array.empty"`.
Targets accept party selectors, including jobs
and player names. Elements are case insensitive and include Fire, Ice,
Wind, Earth, Thunder (or Lightning), Water, Light and Dark. The import
prefers Storm II and accepts either tier of the requested weather as active.
Set `keep_storm.disabled` to true to pause maintenance. The idle condition
applies to all SCH idle preparation, including Arts and Addendum.

Observed Arts drive behavior even during a switch. Light enables Erase and
healer eligibility. Dark enables Aspir, magic bursts and normal nukes.
The burst and nuke slots stay off while this character is the primary healer
or forced to use main cures. Configure `black_magic_burst` and
`black_magic_nuke` in the same common file to change tiers or frequency.

### Testing Helix bursts in battle/ep

The base SCH entry has an empty `helix-burst` slot ahead of conventional
bursts. Only `battle/ep` opts in to `nukes/helix-burst`. Its SCH prepares
Dark Arts and Addendum: Black in battle zones, keeps Firestorm on herself,
and gives Aurorastorm to `primary_healer`. The self assignment wins if SCH
is also the primary healer. Changing the healer affects future Storm casts.

The four-part Light route offers Fire bursts on Fusion and both Light steps.
The EP profile also accepts Liquefaction when you switch routes.
The import prefers a matching Storm, then matching zone weather, then the
highest ready tier among compatible elements. Ties follow the skillchain's
element order. A SCH who only knows Pyrohelix will use it immediately.
Learning Pyrohelix II upgrades that choice automatically. Set
`helix_burst.allow_tier_down` to `true` to allow Tier I when a learned II
is temporarily unavailable.

The trial checks the first three seconds of each closure, with at least
30% MP and 40% target HP. Ebullience is attempted in Dark Arts during
the first second if available. Immanence blocks the attempt. A primary
healer or forced main healer also waits for participants to reach 80% HP.
An active Helix normally leaves the window open for conventional Dark Arts
bursts. EP sets `helix_burst.retry_unbursted_below` to `9999`. If the SCH's
own Helix landed without a magic burst for less than that much initial damage,
she can retry the same spell on a later compatible closure once its recast
is ready. The normal HP, MP and timing checks still apply. A confirmed burst,
another caster's effect or an unknown result stays protected. Set the threshold
to `0` (the library default) to disable retries. Keep `overwrite` false for
these protections. Tracking relies on observed messages and estimated duration.

Use `//gbt varget helix_burst` to inspect the loaded settings. Set
`helix_burst.debug_timing` to `false` to silence timing reports or
`helix_burst.disabled` to `true` to pause this import. The attempt log
records spell selection. Check the actual combat message for a magic burst.

## Configure positioning and camp behavior

Base uses `dynamic_engagement.model`: `frontline` positions relative to the enemy;
`member` uses the configured member-engagement anchor targets. Inspect the job
entrypoint because some jobs directly import frontline positioning.

Common settings include `frontline_engagement.angle`, `distance`, `distance_offset`,
and `member_engagement.targets` / `distance`. Tank alignment uses
`isPrimaryTank()` to apply `tank_alignment.angle` to the current primary tank
and restores the configured frontline angle when that fighter loses the role.

The `xp` melee common file also defines a battle camp. Its `camp.zone`,
`camp.location`, `camp.min_distance`, `camp.max_distance`, `camp.leader_only`, and
`camp.action_types` can cause movement independently of enemy-relative alignment.
When someone runs away from the monster, inspect the camp before changing angles.
Camp distance bounds describe the character's distance from camp.

Check the active zone and camp coordinates before copying an XP profile. A
waypoint route (`waypoints_ex.active`) is another independent movement policy.
Waypoint routes are continuous smart-move jobs. Route-level `corner_radius`
defaults to zero for exact travel; larger values allow earlier, smoother turns.
Points may override `corner_radius` or request an explicit `pause`. Bounce routes
stop and turn around at their endpoints. See `waypointRoute` in the function
reference for the complete configuration. When its policy becomes ineligible,
a route finishes the active segment and waits at the next waypoint.

### Configure Rune Fencer buffs

The base RUN entry maintains Lux in every available slot. Override this
in a child namespace's `actions/lib/common/run.json`. For example, this
requests two Lux and one Tenebrae and leaves Battuta under manual control.

```json
{
  "vars": {
    "keep_runes": { "runes": ["Lux", "Lux", "Tenebrae"] },
    "keep_battuta": { "disabled": true }
  }
}
```

Use `"runes": ["Unda"]` to fill every slot with Unda. To manage runes
manually, set `"keep_runes": { "disabled": true }`. These settings replace
the original `rune_fencer.rune` option. See [rune helpers](functions.md#rune-fencer)
for mixed stacks and level limits.

Each stock import accepts its own `disabled` switch. The base entry points
apply the role and idle conditions shown below.

| Import | Settings key | Base behavior |
| --- | --- | --- |
| `buffs/keep-runes` | `keep_runes` | RUN checks runes before preparation spells in battle and when idle buffs are permitted. In `battle/cleave`, the `priority-waypoints` slot runs between runes and spells, and `!normal-waypoints` removes the later route check. |
| `buffs/keep-aquaveil` | `keep_aquaveil` | Maintain Aquaveil before the other preparation spells |
| `buffs/keep-blink` | `keep_blink` | RUN without /NIN, when neither Blink nor Copy Image is active |
| `ninjutsu/buffs/keep-utsusemi` | `ninjutsu.buffs.utsusemi` | RUN/NIN with Shihei, preferring Ni then Ichi at zero or one shadow |
| `buffs/keep-stoneskin` | `keep_stoneskin` | Idle only on RUN unless `allow_battle` is true |
| `buffs/regen-cycle` | `regen_cycle` | RUN uses self Regen up to IV when no other primary healer is selected or `allow_with_healer` is true |
| `buffs/keep-crusade` | `keep_crusade` | RUN primary tank and PLD, in battle and when idle buffs are permitted |
| `buffs/keep-cocoon` | `keep_cocoon` | RUN/BLU during preparation when Defense Boost is absent |
| `buffs/keep-refueling` | `keep_refueling` | Disabled for RUN by default. When enabled, waits for Haste to wear off |
| `buffs/keep-vallation` | `keep_vallation` | With a rune active, try Vallation then Valiance when neither ward is active |
| `buffs/keep-pflug` | `keep_pflug` | Maintain Pflug with at least one active rune |
| `buffs/keep-swordplay` | `keep_swordplay` | Maintain Swordplay in battle. Set `use_idle` to true to also check it before RUN preparation when `idle_precondition` passes, as in `battle/cleave`. |
| `buffs/keep-battuta` | `keep_battuta` | Maintain Battuta in battle for the primary tank |

Disabling rune maintenance leaves ward automation available for manually
selected runes. Custom entry points can import these actions independently.

If your selected healer does not supply
Regen, set `"regen_cycle": { "allow_with_healer": true }` in RUN action
`vars`. The cycle still waits for an existing Regen effect to wear off.

The base RUN [Blue Magic list](blue-magic.md) starts with Cocoon, Blank Gaze
and five area spells at /BLU49. It adds Frightful Roar at /BLU50, Filamented
Hold at /BLU52 and Light of Penance at /BLU58. At /BLU59 the full list uses
29 of 35 points and 10 of 16 slots. It preserves extras that fit.
To opt into Refueling, set `"keep_refueling": { "disabled": false }` under
action `vars` and add `"array.append(spells)": ["Refueling"]` under
`vars.blue_magic` in a child namespace's `events/run.vars.json`.

### Configure battle enmity

The shared `abilities/use-provoke` import enables Provoke, Animated Flourish,
Flash, Foil, Stun, Blank Gaze and Light of Penance when available. RUN uses this import only as
primary tank. Foil targets the caster and can refresh while its effect is active.
Blue Magic must be set. Pulling uses the separate `provoke_pull` settings.

For example, to reserve Stun for interrupts and opt into two area spells,
put this in a job or namespace common file.

```json
{
  "vars": {
    "use_provoke": {
      "allow_stun": false,
      "allow_aoe": true,
      "aoe_enmity_spells": ["Jettatura", "Geist Wall"]
    }
  }
}
```

Area spells are off by default. The default list also includes Sheep Song,
Soporific, Stinking Gas, Frightful Roar and Filamented Hold.
Keep cones and area spells in `aoe_enmity_spells`.
The `enmity_spells` list runs independently of the AoE switch and defaults
to Blank Gaze followed by Light of Penance. Set it to `[]` to disable that list. Individual switches are
`allow_provoke`, `allow_flourish`, `allow_flash`, `allow_foil` and `allow_stun`.

## Configure weapon skills and skillchains

Useful base switches:

```json
{
  "vars": {
    "ws": {
      "all_out_melee": { "disabled": true, "allow_cleave": false },
      "ws_finisher": { "disabled": true }
    }
  },
  "contributions": [
    {
      "slot": "ws-main",
      "optional": true,
      "actions": [
        {
          "priority": "low",
          "import": "ws/staged/four-part-light",
          "precondition": ["selfMatches('melee', 'ranged')"]
        }
      ]
    }
  ]
}
```

The imported staged library defines the sequence and its settings preset. Its
`ws.multi_stage_settings` can define participants, stage-specific lists, rotation,
and static exclusions. Multi-stage lists also support protected `!` participants
that override manual exclusions, but cannot grant missing weapon skills.

Set `vars.ws.all_out_melee.ws_spacing` to `3` to leave three seconds after the
last tracked party weapon skill on the same target. It defaults to `0`. While
the weapon skill is deferred, other actions can still run. Once an all-out
action starts, it can finish even if another party member uses a weapon skill
during preparation. The setting uses the normal 7.75-second tracking window.

All base entry points place `ws-mp-recovery` immediately before `ws-main`.
Mage MP recovery contributes to `ws-mp-recovery`; normal melee imports use
normal priority in `ws-main`, and the example adds the staged chain at low
priority. Use `!ws-main` to replace the offensive WS policy and explicitly
import every offensive behavior the replacement should retain. MP recovery
remains available independently; clear `!ws-mp-recovery` to disable it too.
The former `finisher`, `ws-priority`, and
`sc-priority` placeholders have been removed; the `ws/ws-finisher` library and
its settings remain available.

Capabilities are exchanged as weapon-skill IDs. Unknown characters wait for
capability information; updates invalidate the plan for its next evaluation.
Derived exclusions appear in compiled output without rewriting source JSON.

```text
gbt jobinfo -sync
gbt jobinfo -all
gbt wsinfo -sync
gbt wsinfo -all
gbt fn test/multi-stage
```

`compileMultiStage(vars.ws.multi_stage)` explicitly prepares a plan without
checking combat readiness. The multi-stage library includes loading compilation;
normal opener/closer checks retain lazy compilation and invalidation. Inspect
`.data/<character>/multi-stage/compiled/<JOB-SUB>.json` after evaluation. Plans
compiled before all capability replies arrive may temporarily exclude characters.

## Initialize and expose reusable functions

Use `loading`, not `load`, for an explicit initialization array:

```json
{
  "loading": [
    { "commands": ["setVar('user.ready', true)"] }
  ],
  "functions": [
    {
      "name": "my-event/status",
      "commands": ["log('My event configuration is loaded')"]
    }
  ]
}
```

Run the function with `gbt fn my-event/status`. A library can also mark an ordinary
action `"on_load": true` to promote it into loading. Keep dependent initialization
steps in one explicitly ordered loading array rather than relying on promotion
order across imports.

Loading actions are evaluated once per action load/recompilation before ordinary
state actions, when automation is enabled, unpaused, player-valid, and past the
zone-entry delay. Conditions still apply; skipped steps are not retried. Keep work
short. Loading does not wait for asynchronous IPC replies. Settings-only reloads
do not recompile actions or rerun loading initialization.

## Test and troubleshoot

1. Create a child of the closest useful parent rather than copying base.
2. Add a common file with only the intended vars/contributions.
3. Select it with `gbt ns -set my-event`, or reload after edits with `gbt r`.
4. Use `gbt slots -t battle` to verify hook names and placement.
5. Inspect variables with `gbt eval getVar('ws.multi_stage')` or a narrower path.
6. Sync capabilities and run the staged test when changing skillchains.
7. Check movement, casts, and competing jobs on each participating character.

| Symptom | Check |
|---|---|
| Namespace missing from list | `.nsconfig` exists; logical/physical name resolves |
| Child folder ignores expected parent | Explicit `inherits_from`, not folder nesting |
| Parent job entrypoint wins | Normal entrypoint specificity; consider common contributions first |
| Contribution warning | `gbt slots`; spelling; job-dependent `required_for` |
| Contribution never runs | Earlier eligible actions; preconditions; replacement/fallback selection |
| Variables do not change | Closer files, character scope, `!` priority, whole-array replacement |
| Clearing with `null` fails | Use `$object.null` or `$array.empty` |
| Unexpected movement | Camp, waypoint, tank angle, engagement model and distances |
| Skillchain excludes someone | Live jobs/skills, static exclusions, selector resolution, compiled plan |
| Saved config disappears on namespace switch | Namespace `main.json` may shadow shared saved preferences |
| A Lua feature is unchanged after `gbt r` | Reload the addon; JSON reload does not reload Lua modules |

`gbt ns -clear` returns to global lookup; with legacy files archived it may no
longer provide your normal setup. Use a known working inherited namespace instead.
`gbt r -ns my-event` performs a temporary namespace load without changing the
saved selection. `gbt r -settings-only` is not sufficient for action-file edits.

## Existing namespaces to learn from

Paths are relative to `settings/namespaces` and reflect the current repository.

| Example | Pattern |
|---|---|
| `xp/.nsconfig` | Small child inheriting `base` |
| `xp/actions/lib/common/common.json` | Shared variables, required caster slots, optional chain contribution |
| `xp/actions/lib/common/(melee).json` | Job-group pull and camp settings |
| `xp/_cleave/actions/lib/common/common.json` | Variable-only specialization: free melee and waypoint activation |
| `sortie/_leshonn/actions/lib/common/common.json` | Empty replacements, custom nuke imports, guarded battle contributions |
| `sortie/_ghatjot/actions/lib/common/common.json` | Encounter-specific contributions and weapon-skill policy |
| `_base/actions/lib/common/whm.json` | Job-targeted buff and healing defaults |
| `_base/actions/lib/ws/staged/four-part-light.json` | Reusable sequence with a participant preset |
| `_base/actions/lib/common/common.json` | Shared defaults and prioritized battle-action import |

Copy the pattern, not encounter-specific coordinates, restrictions, or target
names. Merge new variables into the existing `vars` object and append contribution
entries to the existing ordered `contributions` array instead of duplicating
either top-level key. Every contribution entry requires `slot` and `actions`;
an optional `for` array selects its audience. Repeated slot entries are allowed.

In particular, `xp/cleave` currently inherits `base` directly, not `xp`. Its
physical nesting does not mean it receives XP's camp or chain contributions.

Further details: [slots](action-slots.md), [entrypoints](action-entry-points.md),
[namespace paths](namespace-folders.md), [scoped variables](scoped-variables.md),
[multi-stage participants](multi-stage.md), and [commands](commands.md).
