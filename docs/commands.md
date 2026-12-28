# Gambit command reference

## Smart storage

`//gbt store beitetsu` moves all unlocked copies from Inventory and sorts each
destination to consolidate stacks. For example, moving 4 Beitetsu to a Sack
holding 37 leaves one stack of 41. Display names and full names match
case-insensitively. Use `*` for zero or more characters anywhere in the name.
Without `*`, the name must match exactly.

Put all switches before the item name. Once the name begins, Gambit treats
everything that follows as part of the name, including tokens like `-preview`.
Quotes are optional for multi-word names.

- `//gbt store -mh -preview mog pell*` previews matching items in Mog House storage.
- `//gbt store -preview abdhaljs*` lists matching Inventory items and destinations.
- `//gbt store abdhaljs*` stores every matching item, including Dust and Thread.
- `//gbt store -keep 12 * crystal` reserves 12 of each matching item type.

Matches share a single plan in Inventory order. Earlier matches reserve space
and influence equipment grouping for later ones. A bare `*` matches everything
in Inventory, so preview broad patterns first.

- `//gbt store -preview beitetsu` shows destinations and totals without moving anything.
- `//gbt store -keep 10 beitetsu` leaves at least 10 in Inventory.
- `//gbt store Amini Gapette +3` uses enabled wardrobes. Matching ignores
  upgrade suffixes for destination selection only.
- `//gbt store -mh beitetsu` uses only Safe, Safe 2, Storage and Locker inside
  the Mog House, including for equipment.
- `-bag sack`, `-bag wardrobe2` or `-mh -bag safe2` restricts the selection
  to a single bag in the eligible group.

Ordinary items go to Satchel, Sack or Case. Gambit prefers partial stacks,
then identical items, other upgrade tiers of the same piece, and likely armor
set matches based on name, jobs and level. Free slots break ties. A bag needs
one empty slot to receive items before sorting. If space runs out, excess
stays in Inventory. Wait for confirmation before issuing another store command.

## Other commands

`gbt events sg` saves equipped gear and, on BLU or /BLU, current Blue Magic
assignments. Use `gbt blu save` for spells alone. `gbt blu status` lists spells,
points and slots. `gbt blu check` previews the loaded list and `gbt blu apply`
queues it for idle. See [Blue Magic preparation](blue-magic.md).

`gbt songs` shows tracked party songs, tiers and timers. Use
`gbt panel tracking -set bard_songs` for the [live Bard display](bard.md#tracking-songs-and-tiers).

`gbt equipment resync` clears pending gear requests and held dispatch barriers,
then takes a fresh equipped-slot baseline. Ordinary equipment state updates are
packet-driven; see [equipment queue](equipment.md).

`gbt events reload` reloads only event rules and their configuration variables.
`gbt events` or `gbt events status` shows the single active event file. Its path
is also reported on successful event loading/reloading. Event files do not merge.
Normal action compilation/state is retained. Pending event requests receive
`reloaded` post cleanup; invalid files retain the previous event configuration.
See [event rules](events.md) and [configuring the stock events](stock-events.md).

`gbt events r -e <file>` temporarily selects a named event file through the event
search hierarchy (`.json` optional). `gbt events r -r` reloads the current selection;
plain `gbt events r` or full `gbt r` restores automatic selection. The `-r` flag
also accepts `-reload` and cannot be combined with `-e`. Event subcommands accept `r` for
`reload` and `s` for `status`. Use `-v` with reload to export processed JSON.

Panel controls: `gbt panel`, `gbt panel show`, `gbt panel hide`,
`gbt panel reset-position`, and `gbt panel reload`. Tracking controls:
`gbt panel tracking`, `gbt panel tracking -list`, and
`gbt panel tracking -set <name>`. Panel settings persist per character in the
global `main.json`; see [status panel configuration](status-panel.md).

Use `gbt panel preview warning` or `gbt panel preview error` to temporarily
preview the stock indicator icons. `gbt panel preview clear` restores the
configured tracking display.

`gbt waypoint` attaches a temporary directional waypoint to the status panel.
It can capture the player, current target, a named mob, or explicit coordinates;
see [waypoint sidecar](status-panel.md#attached-waypoint-sidecar).

`gbt slots` lists the current configuration's contribution slots grouped by action
type, with sections sorted alphabetically and slots in their placement order.
Repeated slots appear once at their first occurrence; fallback alternatives retain
their declared order. It includes automatic
section hooks, empty slots, and all fallback alternatives, even when an alternative
was not selected. Reload the configuration after adding or removing slots.
Use `gbt slots -t <action-type>` to show only one section, for example
`gbt slots -t battle`. The action type is case-insensitive.

Use `//gbt` in the FFXI chat input, or `gbt` in the Windower console and scripts. `gambit` is an equivalent addon prefix. Examples below use chat syntax.

`<value>` means a required value; `[option]` means optional. Do not type the angle or square brackets. Quote names containing spaces. Use lowercase command and option names as shown.

This reference describes the commands registered in [commands.lua](../lib/commands.lua). Lua helpers used inside JSON actions are a separate interface; see [functions](functions.md) and [actions](actions.md). Available named functions depend on your loaded gambit and its imports.

## Quick start

```text
//gbt status
//gbt r -a rdm
//gbt enable
//gbt disable
//gbt r -r
//gbt fn -list
```

| Task | Command |
| --- | --- |
| Show current gambit, automation status, and targeting strategy | `//gbt status` |
| Enable / disable all automation | `//gbt enable` / `//gbt disable` |
| Toggle automation | `//gbt toggle` |
| Reload the currently loaded gambit | `//gbt r -r` |
| Load a particular gambit | `//gbt r -a <name>` |
| Load from a namespace | `//gbt r -a <name> -ns <namespace>` |
| Toggle action execution separately | `//gbt actions -toggle` |
| Inspect a variable | `//gbt varget <name>` |
| Evaluate a Lua expression | `//gbt eval [-silent] <expression>` |
| Set or clear the waypoint indicator | `//gbt waypoint [options]` / `//gbt waypoint -clear` |
| List nearby entities | `//gbt moblist [-f <prefix>] [-d <range>] [-t <type>]` |
| List tracked party aggro | `//gbt aggrolist` |
| Log changes in panel aggro membership | `//gbt aggrolist trace on` |

## Automation and actions

| Command | Behavior |
| --- | --- |
| `enable [-quiet]` | Enable automation and reset its current target/timing. |
| `disable [-quiet]` | Disable automation and clear the current target. |
| `toggle` | Switch between enabled and disabled. |
| `status` | Report the loaded gambit, automation state, and strategy. |
| `actions` | Report whether action execution is enabled. |
| `actions -on` or `actions -enable` | Enable action execution. |
| `actions -off` | Disable action execution without disabling the whole automation system. |
| `actions -toggle` | Toggle action execution. |
| `actions -load <name>` | Load and compile a named action set. Prefer `reload -a` when also reloading settings or selecting a namespace. |
| `actions -save-default [-force]` | Write default actions for your character/job. `-force` allows overwriting. |
| `actions -save-local [name] [-force]` | Save a local action file, using the loaded action name when omitted. `-force` allows overwriting. |

Both `enable` and `disable` cancel an active smart-movement job. `-quiet` suppresses redundant status messages when the state is already correct.

## Reloading and namespaces

Namespaces may declare `"abstract": true` in `.nsconfig` to indicate they are
intended as inheritance bases. `ns -list` shows them in gray with `(abstract)`.
Direct loading still succeeds but prints a warning. Abstract ancestors do not
make their children abstract; the flag applies only to the namespace declaring
it. Omitted or `false` means concrete; non-boolean values are rejected.

Namespaces can be inherited by default. Set `"inheritable": false` in a namespace's `.nsconfig` to opt out; this does not prevent selecting that namespace directly. An existing `.nsconfig` containing `{}` permits inheritance. Missing folders or `.nsconfig` files are rejected for both selected namespaces and inherited parents; initialize them explicitly with `gbt ns -set <name> -force`.

`reload` has the alias `r`. It reloads settings/actions, not the addon itself.

| Option | Alias | Behavior |
| --- | --- | --- |
| `-actions <name>` | `-a` | Choose an action set. |
| `-reload` | `-r` | Reload the currently loaded action set, retaining its loaded namespace unless `-ns` overrides it. |
| `-settings-only` | `-so` | Reload settings while bypassing action reload. |
| `-ns <namespace>` | — | Select a namespace for this load. Cannot be combined with `-settings-only`. |
| `-global` | — | Temporarily load in global mode, without a named namespace. |
| `-gambit` | — | Alias for `-global`. |
| `-verbose` | `-v` | Write processed action and event JSON debugging output to `.output` folders for this reload. Off by default. |

Without a namespace flag, reload uses the currently loaded namespace, including global mode. Without `-a` or `-r`, a normal full reload selects actions for your current job. `-r` takes precedence over `-a` when a current action name exists. Reload's `-v` is independent of the logging verbosity setting.

Switching namespaces, reloading actions, and loading a named action set stop
existing follows and cancel queued or resumable movement jobs.

Prefix an action, event, or namespace name with `gambit:` to bypass user
overrides and select the shipped source explicitly:

```text
//gbt r -a gambit:rdm
//gbt events r -e gambit:lib/content/nyzul
//gbt r -ns gambit:follow
```

The qualifier is retained by action/event reloads. Gambit-owned action sets are
read-only and cannot be targets of `actions -save-local`.

```text
//gbt r
//gbt r -a rdm -ns bcnm/cleave
//gbt r -r -v
//gbt r -so
```

`namespace` has the alias `ns`:

| Command | Behavior |
| --- | --- |
| `namespace` | Show the selected namespace, or global mode. |
| `namespace -list` | List namespaces containing `.nsconfig`, alphabetically by full name (case-insensitive). Searches nested folders under the active namespace root, skipping reserved content folders. Underscore aliases are shortened when unambiguous. Does not change selection or reload settings. |
| `namespace -v` | Replay the loaded namespace's description sequence, respecting `!description`, without reloading settings. Outputs nothing when no descriptions are available. |
| `namespace -set <name> [-force] [-parent <namespace>]` | Select an existing namespace and perform a full settings reload for the current job. The reserved names `global` and `gambit` select global mode. Missing folders or `.nsconfig` files warn with an initialization hint and leave selection unchanged unless `-force` is supplied. `-force` ensures the folder and `.nsconfig` exist; if it already exists, it warns and continues. `-parent` initializes a missing `.nsconfig` with `inherits_from` after validating the parent chain. Existing configuration must already name that parent; otherwise selection is rejected without changing it. |
| `namespace -clear` | Clear namespace selection and perform a full settings reload. |

`namespace -set` and `namespace -clear` remember the selection in `settings/players/<character>/main.json` as `default_namespace`, after a successful reload. Startup reads this field only from that base character file; namespace copies are ignored. Job changes retain the selection, and each settings load reports the active namespace. Invalid startup selections report an error and fall back to base settings without deleting the saved preference. `reload -ns` remains a temporary override.

The names `global` and `gambit` are reserved and cannot be used as namespace
folder segments. For reloads, `-ns global`, `-ns gambit`, `-global`, and
`-gambit` are equivalent temporary global-mode selections.

## Target selection

`strategy` (alias `strat`) displays the current strategy with no argument, or sets and saves one:

```text
//gbt strategy manual
//gbt strategy leader
```

| Strategy | Intended behavior |
| --- | --- |
| `manual` | You choose targets by engaging manually. |
| `nearest` | Prefer the nearest aggroing mob. |
| `maxhp` | Pick the eligible aggroing mob with the highest remaining HP percentage. Nearest wins ties. |
| `minhp` | Pick the eligible aggroing mob with the lowest remaining HP percentage. Nearest wins ties. |
| `aggressor` | Proactively acquire enemies rather than waiting for aggro. |
| `leader` | Follow the party leader's target, with an aggro fallback. |
| `puller` | Proactive targeting with additional restrictions on unclaimed mobs engaged with others. |

Targeting settings and eligibility checks still apply.

`target` (alias `ta`) changes your selected target:

```text
//gbt target Enemy Name
//gbt target -name "Enemy Name"
//gbt target -id 123456
//gbt target -index 123
```

`-n` aliases `-name`. IDs and indexes are distinct; this command explicitly supports both. Named targeting uses the context's `findByName` helper, not `findMobWhere`.

### Ignore list

| Command | Behavior |
| --- | --- |
| `ignore` or `ignore -t` | Add the current enemy by index and current zone. |
| `ignore -name "Enemy Name" [-zone]` | Add a name rule, optionally limited to this zone. |
| `ignore -t -name` | Create a name rule using the current target's name. |
| `ignore-list -show` | Display the list. Alias: `il`. |
| `ignore-list -remove <entry>` | Remove an entry by its list position. |
| `ignore-list -downgrade <entry>` | Toggle an entry's lower-priority behavior. Alias: `-down`. |

Options for `ignore`: `-target` aliases `-t`; `-note "text"` stores a note; `-always` ignores even aggroing enemies; `-downgrade` (or `-dg`) lowers targeting priority instead of completely excluding the mob. Ordinary ignore rules can still allow aggroing enemies. Changes are saved.

## Movement and interaction

| Command | Behavior |
| --- | --- |
| `follow -target [-distance <yalms>]` | Follow the current selected target. Aliases: `-t`, `-d`. Default distance comes from settings. |
| `follow -cancel` | Cancel smart movement. Alias: `-c`. |
| `follow -toggle [-d <yalms>]` | Cancel the current movement job, or start following the selected target. |
| `move -x <number> -y <number> [-r <radius>]` | Move to coordinates. With `-r`, choose a random destination within that many yalms of the center. If only one coordinate is supplied, use your current value for the other center coordinate. |
| `run -start` / `run -stop` | Start or stop running. |
| `walkmode [-on or -off]` | Set walk mode; no option toggles it. |
| `align [-target <name>] [-distance <yalms>] [-angle <degrees>] [-wait <seconds>]` | Align relative to the named or currently selected target. Defaults: distance 1, wait 10 seconds. Aliases: `-t`, `-d`, `-a`, `-w`. |
| `align -cancel` | Cancel smart movement. Alias: `-c`. |
| `touch -t` | Interact with the selected entity. Also accepts `-name <name>` (`-n`) or `-id <id>`. |
| `tap -t` | Interact, then press Escape twice to leave dialog/clear selection. Also accepts `-name <name>` or `-id <id>`. |
| `sendkey [<count>x] <key> ...` | Send a sequence of Windower key names. An explicit multiplier applies only to the next key; bare numbers remain key names. Alias: `sk`. |
| `keybroadcast [on\|off\|toggle] [-zone]` | Mirror menu navigation keys to other clients. Shift+Alt+K starts global broadcast and Ctrl+Alt+K starts same-zone broadcast. Either stops an active broadcast. Alias: `kb`. |
| `regen-item-index` | Regenerate `meta/generated-item-name-index.lua` from installed item resources. English short and long names use validated ID hints; missing or stale hints fall back to resource searches and cache results in memory. Ambiguous names retain resource-search behavior. |
| `profile on\|off` | Enable or disable load timings in chat and `.data/load-profile-<character>.log`. Disabled by default. The local choice survives addon reloads, allowing startup measurements. Use `profile on` before reloading the addon or actions, then `profile off` when finished. |

`touch` and `tap` operate at close range (the helpers default to 6 yalms); they do not automatically approach distant targets. Both accept `-all` to forward the interaction through the external Send addon to all characters. Without a target option, they do nothing.

Following players while disengaged adds stable per-character spacing (0.15–0.75
yalms beyond the configured distance) and slightly different restart thresholds.
Lateral offsets stay within the configured follow-offset range. Followers keep
their travel heading when stopping, avoid small steering corrections while far
away, and drop lateral offsets when falling behind. Engaged follows, monster
follows, combat alignment, and reaction movement retain their usual behavior.

`align -angle` also accepts `frontside`, `backside`, `left`, `right`, `side`, or a range such as `"180+/-30"` / `"150-210"`. Flexible ranges permit alternate destinations after movement timeouts. See [flexible alignment](functions.md#flexible-alignment). The command's default `-wait` remains 10 seconds, shared across attempts.

```text
//gbt follow -t -d 3
//gbt follow -c
//gbt move -x 12.5 -y -40
//gbt touch -name "Home Point"
//gbt sendkey escape escape
//gbt sendkey 3x down enter
//gbt sendkey 3 enter
```

Run `//gbt kb on` on the client you want to control from to use Windower's Send
addon and send arrow keys, Enter, and Escape to `@others` in any zone. Use
`//gbt kb on -zone` to send those keys through Gambit only to other clients in
your current zone. `//gbt kb -zone` toggles the same-zone mode. Load an updated
Gambit on each client. Use `//gbt kb off`, Shift+Alt+K, or Ctrl+Alt+K to stop either mode.
It starts off on login, and key presses in open chat boxes are skipped.
Start the characters on the same menu screen, since the broadcast sends
key presses independently of each character's menu options.

## Named functions

`function`, `func`, and `fn` are equivalent. These run functions registered by loaded gambit JSON files.

```text
//gbt fn -list
//gbt fn -name sneak_self
//gbt fn -name example amount:3 enabled:true
//gbt fn -name example -stop
//gbt fn -name example -retry
```

| Option | Behavior |
| --- | --- |
| `-list`, `-l` | List registered function names and descriptions. Also the default when no name is supplied. |
| `-name <name>`, `-n` | Select a function. |
| `key:value` | Supply a parameter exposed as `params.key`. Numbers and `true`/`false` are converted; other values remain strings. Quote the whole argument if it contains spaces. |
| `-silent` | Suppress routine execution messages. |
| `-stop`, `-cancel`, `-exit` | Request that the named running function exit. |
| `-retry` | Clear a non-running function's runtime-error quarantine and try again. Reload also clears quarantine. |
| `-send <recipient>` | Forward the function command through the external Send addon. |
| `-max <count>` | Intended iteration limit; currently passed through as text without numeric conversion. Prefer the function's JSON `max_iterations` property until this is corrected. |

Functions can repeat until their conditions fail or they explicitly stop. Reloading settings causes running functions to exit. Their JSON definitions can configure frequency, iteration limits, and re-entry behavior.

On load, Gambit also registers these Windower shortcuts:

| Shortcut | Expands to |
| --- | --- |
| `gbtfn <name>` | `gbt func -n <name>` |
| `gbtta <name>` | `gbt target -n <name>` |
| `varget <name>` | `gbt varget <name>` |
| `varset <name> <value>` | `gbt varset <name> <value>` |

List functions with `//gbt func -list`. Filter by a case-insensitive, literal prefix with `//gbtfn -f abyssea` or `//gbtfn -filter abyssea`. Filtering implies listing. The earlier forms `//gbt func -list -prefix abyssea/` and `//gbtfn abyssea/ -list` remain supported. Descriptions are shown with matching functions; the count reports only matches. `//gbtfn <name>` without listing options still executes the named function.

## Variables and Lua evaluation

| Command | Behavior |
| --- | --- |
| `varget <name>` | Read a variable from the latest available action context. |
| `varset <name> <value>` | Set a variable. Converts numbers, `true`, `false`, and `nil`; other values are strings. Always supply a value. |
| `eval [-silent] <Lua expression or script>` | Execute Lua in a fresh temporary action context. A leading `-silent` suppresses the returned value. Errors and output from the Lua code still appear. |

```text
//gbt varget keep_silence.targets
//gbt varset example_enabled true
//gbt eval 2 + 5
//gbt eval partyHasJob('WHM', 'SCH')
//gbt eval vars.keep_silence.targets
//gbt eval -silent setVar('vars.example_enabled', true)
```

`eval` supports normal context helpers and guarded error reporting. It is not read-only: calling a movement, casting, or variable-setting helper performs that operation. Expressions return their value; scripts need an explicit `return` to produce a result. Windower command parsing still applies, so avoid assuming a semicolon will reach Lua unchanged.

## Waypoint indicator

```text
//gbt waypoint [-name <name>] [-t | -n <mob-name> | -pos <x,y>] [-d] [-range <near,mid,far>]
//gbt waypoint -clear
```

| Option | Behavior |
| --- | --- |
| `-name <name>` | Set the displayed waypoint name. Quote names containing spaces. |
| `-t` | Capture the current target. |
| `-n <mob-name>` | Find and capture a live mob by name. Quote names containing spaces. |
| `-d` | Track the selected target or named mob by entity ID so its moving position refreshes. Requires `-t` or `-n`. |
| `-pos <x,y>` | Capture an explicit coordinate pair. Do not put spaces around the comma. |
| `-range <near,mid,far>` | Set the green, yellow, and far range values. Defaults to `10,30,50`. |
| `-clear` | Clear the command override and restore a waypoint saved in panel settings, if present. |

Choose at most one of `-t`, `-n`, and `-pos`. With none of them, the waypoint
captures the player's current position. Without `-d`, target and named-mob
commands snapshot the entity's current coordinates. With `-d`, they store its
entity ID and follow its movement. An omitted `-name` uses the selected mob's
name; player-position and explicit-coordinate waypoints use `Waypoint`.
Fixed waypoints remain visible beyond the configured `far` value; beyond `mid`
their indicator stays red. Dynamic waypoints also remain red while their entity
is resolved, regardless of distance. They turn gray only when the entity
disappears, then continue pointing toward its last known position.

## Nearby entity list

```text
//gbt moblist [-f <name-prefix>] [-d <range>] [-t <npc|mob|player|all|spawn-type>]
```

`moblist` prints valid targets from nearest to furthest. `-f` applies a
case-insensitive starts-with name filter, `-d` sets the maximum horizontal
distance (default `50` yalms), and `-t` limits results to NPCs, hostile mobs,
players, all types, or an exact numeric `spawn_type`. Each result includes its
type, distance, 16-point compass direction, entity ID, and hexadecimal index.

```text
//gbt moblist -f gob -d 30 -t mob
//gbt moblist -t 16
```

## Configuration

`show` prints scalar settings. `config` accepts multiple options, for example:

```text
//gbt config -distance 20 -chasetime 15
//gbt panel show
//gbt verbosity -level normal
```

| `config` option | Aliases | Behavior / accepted range |
| --- | --- | --- |
| `-distance <number>` | `-d` | Maximum targeting distance; clamped to 3–50. |
| `-distancebuffer [number]` | `-db` | Nonnegative distance added only when retaining an already-selected, unclaimed target; defaults to 5. Omit the value to display the buffer and effective retention distance. |
| `-distancez <number>` | `-z` | Maximum vertical targeting distance; clamped to 1–50. |
| `-strategy <name>` | `-strat` | Set targeting strategy. |
| `-followd <number>` | `-fd` | Default follow-command distance; clamped to 1–10. `0` transiently follows the target's exact position, without model-radius or spacing offsets, until zoning or mounting. |
| `-follow-offset <number>` | `-foff` | Nonnegative horizontal follow offset. |
| `-chasetime <seconds>` | `-ct` | Maximum chase time; clamped to 5–60. |
| `-skillchaindelay <seconds>` | `-scdelay`, `-scd` | Skillchain delay; requires a positive input and is capped by Gambit's maximum skillchain time. |
| `-targetingduration <seconds>` | `-td` | Targeting duration; clamped to 1–20. |
| `-cloudpanel on/off` | `-cp` | Retired; displays a notice without changing saved settings. Use `gbt panel show`. |
| `-rawdistance on/off` | `-rd` | Toggle raw-distance mode. This option alone does not trigger a settings save. |
| `-debugging on/off` | — | Toggle action/execution diagnostics. Debug logging verbosity implicitly enables these diagnostics without changing this saved setting. |
| `-stt on/off` | — | Toggle slower target transitions. |
| `-spt on/off` | — | Toggle skipping packet targeting. |
| `-pretarget on/off` | — | Toggle pre-targeting. |
| `-partytarget on/off` | `-pt` | Stores a setting currently marked unused by the implementation. |
| `-enhanced-aggro [on/off]` | `-ea` | Require recent party aggro evidence for automatic selection of unclaimed engaged mobs. Defaults to on. Omit the value to query the current setting. |
| `-tabs` | — | Deprecated; reports that the setting is no longer used. |

Configuration changes normally save automatically. The raw-distance exception is noted above.

Enhanced aggro detection defaults to on when a character has no saved value.
To enable it for a character whose saved setting is off, use
`//gbt config -enhanced-aggro on`. Gambit collects and shares recent directed
enemy actions in batches within the same zone and party or alliance, regardless
of this setting. Party claims qualify immediately. The acquisition filter
automatically pauses in instanced zones, Walk of Echoes, or while you have
Level Restriction, Battlefield, Reive Mark, or Elvorseal. The saved preference
applies again when you leave the activity. When the filter is active, an
unclaimed engaged enemy needs party aggro evidence before automatic selection.
A previously observed party or shared claim continues to count while the enemy
remains locally visible, alive, engaged, and claimable. The target strategy still chooses among eligible enemies within
local targeting range.

`verbosity` displays the current log level; `verbosity -level <level>` changes and saves it. Levels: `normal` (0), `verbose` (1), `comment` (2), `debug` (3), `trace` (4). The `debug` and `trace` levels also imply `config -debugging on`; lowering verbosity restores the independently configured debugging state.

## Inspection and diagnostics

| Command | Alias | Behavior |
| --- | --- | --- |
| `iteminfo [-verbose]` | `ii`; option `-v` | Inventory occupancy and gil; verbose adds stored currency information and other bags/wardrobes. |
| `jobinfo [-name <character-or-trust>]` | `ji`; option `-n` | Show your live job information, another character's cached IPC job information, or a Trust's jobs by spell or party name. Quote spell names that contain spaces, as in `jobinfo -n "Prishe II"`. |
| `jobinfo -send` | — | Broadcast your job information to other local Gambit instances. |
| `jobinfo -all` | `ji -all` | List yourself, cached characters, and Trusts currently in your party or alliance alphabetically. Trust entries show main and sub jobs without levels. |
| `jobinfo -check` | `ji -check` | List the current party and alliance by roster slot. Flag each member whose job information is missing. |
| `wsinfo [-name <character>]` | option `-n` | Show a character heading followed by an indented list of weapon-skill names; defaults to yourself, refreshed from live abilities. |
| `wsinfo -all` | — | Show every cached character's weapon-skill names, with characters ordered alphabetically. |
| `wsinfo -send` | — | Broadcast your current weapon-skill capability IDs. |
| `wsinfo -sync` | — | Ask every local Gambit instance to broadcast its weapon-skill capabilities, including yourself. |
| `jobinfo -sync` | `ji -sync` | Ask all local Gambit instances to broadcast their job information, including your own. Also runs automatically on addon load and login. |
| `jobset <character> <job-spec>` | — | Set and broadcast a character's job information. Examples: `WHM`, `WHM/RDM`, `WHM75`, `WHM75/BLM37`. Omitted levels default to 1. |

| `targetinfo [-target <symbol>] [-save [-note "annotation"]]` | `ti`; option `-t` | Show entity details. Defaults to `t`; examples include `me`, `p1`, and `player`. `-save` writes JSON under `data/`. A note appears in the log and JSON and gives the capture a timestamped filename. |
| `rollinfo` | `ri` | Show tracked Corsair rolls; the latest roll is marked with `*`. |
| `buffs` | — | List your active buffs and their IDs. |
| `mobbuffs [-limit bt/trust/mob]` | `mb`; option `-l` | Show tracked effects and their sources, optionally filtered to battle target, trusts, or enemies. This is observed effect history, not a complete server buff query. |
| `aggrolist` | — | Show aggro observations and party or shared claims with each mob labeled engaged, idle, or not visible. A visible idle mob appears while it still has a qualifying claim or fresh aggro evidence. Aggro evidence expires 15 seconds after the last qualifying action or live confirmation. |
| `equipment -slot <slot> [-verbose]` | Options `-s`, `-v` | Show the equipped item and augments in a slot; verbose adds bag and item IDs. |
| `cancelbuff -name <buff>` | `cb` | Queue cancellation of a buff. Option aliases: `-names`, `-buff`, `-buffs`, `-n`, `-b`. Always supply one of these options. |
| `colortest [number]` | — | Display the chat color palette, optionally printing a selected color first. |
| `exp` | — | Development diagnostic: prints language and a Refresh spell lookup. It does not manage experience points. |

Manual job records are session-only and use the same cache as live IPC updates.
Names are normalized (for example, `sTERIS` becomes `Steris`), and job abbreviations
are case-insensitive. Each update replaces the whole record; omitting a subjob
removes the previously recorded subjob. Subsequent live IPC broadcasts overwrite
manual entries normally. Your own context still uses live player information.
There is no clear option. Existing inspection (`jobinfo -n Steris`) and `-send`
remain available; level-up-triggered broadcasts are not introduced by this command.
| `face` | — | Registered placeholder; prints “Not implemented.” |
| `showfollow` | — | Registered placeholder; prints “Not implemented.” |

```text
//gbt ti -t me
//gbt mb -l bt
//gbt equipment -s main -v
//gbt cb -n "Sneak"
```

There is currently no registered `gbt help` command. This document covers the built-in command handlers; named functions and their parameters are defined by the loaded JSON files.
