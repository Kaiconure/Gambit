Return to the [main documentation page](../readme.md).

# Actions

*Actions* are used to control the steps that are taken when a given condition is met. The most important components of an action are the condition (driven via the `when` clause) and a set of commands that will be executed when the condition is met (the `commands` array).

Gambit uses an *action cycle* of 2 Hz (twice per second). In each cycle, Gambit will run down the list of actions  in order until it finds one whose `when` condition is satisfied. It will then execute the associated commands and end the current cycle. If no conditions are met, the cycle will end without any commands being executed.

## Equipment during spells and abilities

The stock roll, skillchain, cure, nuke, magic burst, Aspir, elemental mitigation, and Umbril mitigation actions leave equipment changes to [stock events](stock-events.md). Their former casting, battle, and gear inheritance settings are no longer used.

Configure gear in event variables instead: `gear.rolls` for rolls, `gear.weapon_skills.pre` for weapon skills, and `gear.spells` for general, category, magic burst, and named spell sets. Use `gear.idle` and `gear.battle` for restoration sets. These variables belong in event vars files, rather than action vars files.

Actions that equip gear for a specific operation, such as selecting an Abyssea proc weapon, a bard instrument, ammunition, or an enchanted ring, still handle that equipment themselves.

### Spell dispatch and movement

For automated spells, Gambit stops normal movement and prepares precast equipment at the same time. The spell keeps its place in the equipment queue until the character has been stationary for 250 ms. Time already spent standing still counts, even with an active follow job. If position history is missing, Gambit waits for fresh samples. If movement continues for two seconds, it cancels the pending cast.

Normal movement remains paused during the cast. A new face-away or priority retreat can take control immediately. Gambit cancels an unsent spell and runs its cleanup once. A spell already sent can be interrupted by movement. Neither case retries the spell on release. The action list can select it again on a later evaluation. Waypoint hooks retain their own stop delay, and ranged attacks retain their existing preparation.

### Measuring magic burst startup

Set `vars.black_magic_burst.debug_timing` to `true` in your action variables to trace spells from `nukes/black-magic-burst`. The library default is `false`. Look for `Spell timing` after the spell resolves. This example uses simulated timings in milliseconds.

```text
Spell timing Fire III (ms) | prep 20 | setup 30 | events 30 | gear 400 (swaps 1) | movement 250 | overlap 220 | job yes | stationary 0 | confirm 420 | total 900
```

| Field | Interval |
| --- | --- |
| prep | Burst announcement through the call to `useSpell`, including any job ability |
| setup | Spell and target checks, including stopping movement, until packet submission to Gambit |
| events | Precast event processing and equipment submission until Gambit starts waiting for gear |
| gear | Time until the equipment queue reaches this spell. This can include earlier work. The swap count covers only changes queued by this spell's precast rules. |
| movement | Time from the movement pause request until the character is settled |
| overlap | Time shared by the movement and equipment waits. The total counts this interval once. |
| job | Whether Gambit paused an active normal movement job |
| stationary | Time already spent standing still when preparation began |
| confirm | Dispatch to the game's cast-start notification, including client and network time |
| total | Burst announcement to cast start, excluding casting and recovery |

A dash means the measurement was unavailable. If no cast start was observed, the line includes the outcome. Spells skipped before submission produce no timing line.

### Choosing a Helix burst tier

For fast skillchains, set `"force_tier_down": true` in `vars.helix_burst`. The
`nukes/helix-burst` import then considers only Tier I spells across all eligible
elements. If none are ready, it skips the Helix burst. This takes precedence
over `allow_tier_down`.

Both flags default to `false`. For each element, Gambit uses Tier II if learned
and Tier I otherwise. Set `"allow_tier_down": true` to also permit Tier I when
a learned Tier II is unavailable, such as during recast.

### Dragoon wyvern maintenance

Import `{"import": "gambit:buffs/keep-wyvern"}` in idle and battle actions.
The import runs for main-job DRG in pet-friendly zones. Set
`vars.keep_wyvern.disabled` to `true` to suspend all maintenance.

| Ability in priority order | Stock behavior | Setting in `vars.keep_wyvern` |
| --- | --- | --- |
| Call Wyvern | Summon when no pet is present | Enabled with the import |
| Restoring Breath | Off | Enable `use_restoring_breath` to trigger in battle at or below `restoring_breath_max_hpp` (50% Dragoon HP). The wyvern chooses the recipient. |
| Steady Wing | On in battle | Set `use_steady_wing` to `false` to skip it. |
| Spirit Link | Off | Enable `use_spirit_link` to spend HP in idle or battle when wyvern HP is at or below `max_pet_hpp` (50%) and Dragoon HP is at or above `min_player_hpp` (90%). |
| Deep Breathing | Off | Enable `use_deep_breathing` to enhance the next breath whenever ready in battle. It is not reserved for healing. |

## The Basics

### Library imports versus in-place actions

Both entry points and imported libraries can define a top-level `imports` array. Its entries can be direct strings or import objects, including a mixture of both:

```json
{
  "imports": [
    "lib/setup",
    "lib/checklists/all"
  ]
}
```

These imports are resolved in the separate, non-executable imports area. Libraries can recursively import variables, macros, named functions, and explicit loading actions without placing ordinary actions into the caller's battle/idle/etc. list. Explicit `loading` actions still run at load; named `functions` remain callable functions.

A library's top-level `actions` array continues to replace its import at the caller's position. Use `actions` for rules that should execute in that area, and top-level `imports` for dependencies outside it. Imported actions inherit preconditions and scoped variable overrides. Named actions in `actions` keep their inherited preconditions when called manually. Entries declared in `functions` use their own `precondition` and `when`, with variable scopes inherited from the import.

A direct string in top-level `imports` is shorthand for `{"import": "a"}`. Use the object form for options such as `with_vars`, `precondition`, or `silent`. Grouped objects such as `{"imports": ["a", "b"]}` remain supported.

### Branch preconditions

Use `precondition` to check whether Gambit should consider an import, imported
library, slot, contribution or individual action. A string or an array of Lua
expressions is accepted. All expressions must pass, in order.

During one pass through an action list, Gambit checks each branch when first
reached and reuses the result for its descendants. If an outer check fails,
Gambit skips the inner checks, action scopes, `when`, commands and `else`.
The next pass starts fresh. Manual calls evaluate their own conditions.

**Keep preconditions free of side effects.** Older versions repeated import
checks for each child. Move target selection, spell selection and enumeration
into the individual action's `when`. Put state changes in `commands`.
Two imports of the same file are independent. An import's check sees its
own `with_vars` scope even when a child overrides the same variable.

For example, an imported library can restrict its whole branch to Dark Arts
and add a second check just for the nuke contribution.

```json
{
  "precondition": ["hasDarkArts()"],
  "contributions": [
    {
      "slot": "black-magic-nuke",
      "precondition": ["me.mpp >= 50"],
      "actions": [
        { "import": "nukes/black-magic-nuke" }
      ]
    }
  ]
}
```

Preconditions control execution. Variables and macros still load. A failed
precondition leaves replacements in force. Changes to a contribution's
`for` match can restore inherited actions or select a fallback. Explicit
`loading` steps ignore file and contribution preconditions and retain
existing caller import checks.
Entries in `functions` retain their own conditions. Processed action output
lists inherited expressions and sources in `_inheritedPreconditions`.

### Role-based common files

Gambit loads matching job groups as usual. It automatically applies
`isHealer()` to executable branches from `lib/common/(healers).json` and
`isNuker()` to those from `lib/common/(nukers).json`. Singular filenames
work too. The checks follow nested imports and contributions. An independent
import of the same action from a job file remains independent.

For [action contributions](action-slots.md#conditional-replacements) the
implicit role also determines whether a replacement participates. For example,
an empty replacement in `(nukers).json` stops suppressing inherited actions
when SCH leaves Dark Arts. An explicit `precondition` only gates execution.

Set `"implicit_role": false` at the top of a common file to skip its automatic
check. Explicit preconditions still apply. Other groups, inverse filenames,
entry point selection and event rules keep their existing behavior.
See [role helpers](functions.md#primary-healer-and-scholar-arts).

Spell, job ability, and weapon skill commands wait on matching packet observations, even when no event handlers are configured. Equipment preparation has a separate bounded wait; action deadlines begin at dispatch. Missing notifications and rejections return control rather than leaving automation waiting indefinitely.

Spells allow up to two seconds for casting to start, then wait for completion or interruption and apply two seconds of recovery padding. Job abilities retain their ability-specific minimum spacing from dispatch. Weapon skills wait for their result plus a one-second safety margin; deliberate skillchain spacing remains separate. Items and pet commands retain their existing timing.

In order to use actions, a very basic understanding of [JSON](https://www.w3schools.com/whatis/whatis_json.asp) and [Lua](https://www.lua.org/about.html) would be helpful but not required. JSON is used to define the overall structure, and *very* simplified Lua expressions are used to drive your conditional triggers (`when`) and corresponding `commands`. 

The important parts of Lua to understand are [functions](https://www.lua.org/pil/5.html) and [logical operators](https://www.lua.org/pil/3.3.html), but you will *probably* have a more pleasant learning experience by viewing and modifying examples than by reading language docs.

I recommend downloading a free code editor like [Visual Studio Code](https://code.visualstudio.com/download) (preferred) or [Notepad++](https://notepad-plus-plus.org/downloads/) (also great).

Actions sets are defined using JSON files under the Gambit addon directory:

```bash
./settings/players/<character-name>/actions
```

By default, an action file named after your current job/sub job will be loaded. If you are a RDM50/BLM25 named Shrek, then actions would be loaded from:

```
./settings/players/Shrek/actions/rdm-blm.json
```

If a job/sub job file cannot be found, a file named for your current main job will be loaded instead. This is actually the way Gambit generates new action files for you when running`//gbt actions -save-default`.

```
./settings/players/Shrek/actions/rdm.json
```

If no matching actions file can be found, default values will be loaded. The default actions file is defined in the following location:

```
./actions/defaults/default-actions.json
```

I don't recommend editing the default actions, but if you do so just be sure to back up your changes in case they get overwritten by a version update.

See [Bard configuration](bard.md) for Bard settings and samples.

## Anatomy of an Action

As mentioned above, actions are defined in JSON and use Lua to determine `when` they should trigger and how they should behave (`commands`).

A ~~picture~~ *example* is worth a thousand words, so why not start there. Let's say we want an action that will nuke our target mob with the black magic spell *Fire*.

``````json
{
    "when": "canUseSpell('Fire')",
    "commands": "useSpell()"
}
``````

In plain English, this action says:

> When I'm able to use Fire, use it.

That's pretty straightforward. This will cause you to nuke with Fire as fast as your recast timers allow, until the battle is over.

As straightforward as this is, it may not be incredibly useful on its own. For one thing, we'll probably burn through MP rather quickly (pun sort of intended). To address this, we'll add a `frequency` setting to ensure we use the spell at most once every 10 seconds.

``````json
{
    "when": "canUseSpell('Fire')",
    "commands": "useSpell()",
    "frequency": 10
}
``````

The above is all fine and good, but we're RDM50 now and we want to start using Fire II instead. One option is to just edit the `when` part to use Fire II, but we could actually turn this into something that's more flexible:

``````json
{
    "when": "canUseSpell('Fire II', 'Fire')",
    "commands": "useSpell()",
    "frequency": 10
}
``````

This demonstrates that the *canUseSpell* function actually allows us to specify any number of spells. It will go through the list, stopping at the first one that is usable at the time it's checked.

In plain English, the above action says:

> Every 10 seconds, use the best available of Fire II or Fire on the enemy.

We can also change tack a bit here -- what if we want to cycle through several tier-2 black magic nuking spells, rather than just blasting with fire?



``````json
{
    "when": "canUseSpell(randomize('Thunder II', 'Blizzard II', 'Fire II'))",
    "commands": "useSpell()",
    "frequency": 10
}
``````

The *randomize* function just randomizes the list so that it's not always in the same order. This causes *canUseSpell* to find the first usable spell from a randomized list rather than a fixed one.

In plain English, this new action says:

> Every 10 seconds, pick a random spell from Thunder II, Blizzard II, or Fire II, and cast that on the enemy.

The [action functions](./functions.md) section goes into detail on all of the various functions available to you for use in actions. Similarly, the [action library](./action-library.md) section will cover some of the pre-defined actions that are ready for you to use out of the box.

We've seen `when`, `commands`, and `frequency` in use so far. Here's the full list of properties you can make use of in your actions:

`command_lua` accepts a Lua source string or an array of source lines joined
with newlines. Gambit runs the block as one function after the action's
conditions pass, then runs `commands`. Locals span lines within the block.
A normal `return` exits the block and lets `commands` continue. An error skips
the remaining commands and uses the normal action error handler. An `else`
branch can also use an object with `command_lua` and/or `commands`.

- **when** - The condition(s) under which the action will be triggered. This can either be a string (as you've seen), or an array of strings that are internally AND'ed together when determining if the conditions have been met. For example, the following "when" specifications mean the exact same thing (though the latter might be considered more readable as the number of conditions grows).

```json
"when": "me.hpp > 20 and canUseSpell('Fire II')"
```

```json
"when": [
    "me.hpp > 20", 
    "canUseSpell('Fire II')"
]
```

- **commands** - The set of commands to execute if the *when* condition is met. This can be either a string (single command) or an array (multiple commands).

- **comment** - *Optional* This is human-readable text that can be used to help describe what the action is doing.

- **delay** - *Optional* This is a number controls how long you must be in the current *action category* (see below) before this action is allowed to execute. For example, a *delay* value of 5 on our nuking action above would cause us to wait 5 seconds before starting to cast.

- **disabled** - *Optional* This Boolean (true or false) value allows you to turn off the current action without deleting it.

- **frequency** - *Optional* This is a number that sets the maximum frequency, in seconds, at which this action is allowed to trigger. If omitted, it will be executed as often as the condition is met -- assuming no higher priority actions are triggered first! If `when` is also omitted or blank, frequency defaults to one second to avoid starvation. An explicit frequency is always honored, including `0`.

  Note that the special string value `infinity` (or `inf` for short) can be used to specify that an action can only be executed once within the given scope.

- **import** - *Optional* This allows you to pull in externally defined actions. Those actions will be inserted in place of the importing action. An **import** directive causes all other action properties to be ignored, with the exception of **disable** (which will cause the import to be skipped).

- **scope** (optional) controls when frequency and miss timers reset. By default they run globally. Use `zone` for zone changes, `battle` for action mode transitions, or `target` for both battle transitions and changes to the current battle target (`bt.id`). Switching A → B → A while engaged starts a fresh target scope each time. Refreshing the same enemy or moving the cursor leaves it intact.
- **scoped_enumerators** (optional) resets an action's iterators on a `zone`, `battle`, or `target` scope change when set to `true`. Otherwise the rotation continues from its previous position.

- **scope_variable** - Required with `"scope": "variable"`. A variable path or a
  non-empty array of paths, using `getVar` path syntax (optional `vars.` prefix).
  The action runs initially, then only when at least one watched value differs
  from its last successful execution. Paths resolve in the action's effective
  `with_vars` scope. Nil is a valid value; tables are compared structurally using
  copied snapshots, so in-place edits count. Failed conditions, failed commands
  and incomplete actions do not consume the scope. Successful execution of either
  `commands` or `else` consumes it. Reload/recompilation resets it.

```json
{
  "name": "frontline_engagement/recalculate",
  "when": "true",
  "scope": "variable",
  "scope_variable": [
    "frontline_engagement.distance",
    "frontline_engagement.distance_offset"
  ],
  "frequency": 0,
  "delay": 0,
  "commands": [
    "setVar('frontline_engagement._distance', max(0.125, (vars.frontline_engagement.distance or 0.5) + (vars.frontline_engagement.distance_offset or 0)))"
  ]
}
```

Variable scope retains the watched values from immediately before commands run.
Changing a watched variable inside those commands therefore allows another run.
Frequency, delay and preconditions still apply; use a finite frequency rather
than `"infinity"` if the action should run again when a value changes.

For a derived value, use `"scope": "expression"` with a single Lua expression:

```json
{
  "scope": "expression",
  "scope_expression": "(vars.frontline_engagement.distance or 0.5) + (vars.frontline_engagement.distance_offset or 0)",
  "when": "true",
  "frequency": 0,
  "commands": ["log('The effective distance changed')"]
}
```

The expression is compiled once and evaluated in the action's effective context.
Use a side-effect-free expression returning exactly one value (including nil).
Only a change to its result permits another execution; changing an input without
changing the result does not. Table results use copied structural snapshots, as
with variable scope. Pre-execution snapshots, timing, retry and reload behavior
are the same. Invalid expressions or evaluation errors disable/report the action
through normal action error handling. Multiple return values are rejected.

   

## Action Categories

We've looked at an action example above, but that may not make sense in all situations. You're not *always* in battle, and there are often things you'd like to do between fights. 

Gambit allows you to define distinct, independent actions based on current conditions. There are five categories available you:

- **battle** - These are actions that are executed in the heat of battle. Note that you will always transition out of idle/pull into battle if a mob is aggroing you or a party member.
- **dead** - These are actions that will be performed in the unfortunate event of your death. You could send a tell to your bestie to give you a rez, or return to your home point.
- **idle** - These are actions that will be performed when outside of battle. This could be used to recast buffs, remove status ailments, cycle Trusts, or allow for recovery of MP.
- **idle_battle** - These are actions that can only be executed while using the `manual` targeting strategy. These will be fired when you are disengaged (idle) but your party leader has acquired a battle target.
- **mounted** - These are actions that will be performed when you are riding a mount (rented chocobos or personal mounts).
- **pull** - These are actions that will be performed when no *Idle* actions remain and a mob is ready to be pulled. This could be used to move into position, or use a pulling spell/ability.
- **resting** - These are actions that will be performed when you are resting (i.e. "taking a knee"). This could be used to trigger standing up when HP or MP has recovered to a certain point.

In JSON, each of these categories is defined as an array of actions. The top-level definition would look like the following:

```json
{
    "idle": [],
    "pull": [],
    "battle": [],
    "idle_battle": [],
    "mounted": [],
    "resting": [],
    "dead": []
}
```

The nuking action we described above would make the most sense under the *battle* category.



Return to the [main documentation page](../readme.md).
