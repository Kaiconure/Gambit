# Status panel prototype

The panel appears while logged in, including while automation is disabled. Drag
its title bar to move it. Click `[on]` / `[off]` beside the title to use Gambit's
normal toggle command; commands and hotkeys continue to update the same state.
The active strategy appears beside the toggle, for example `[on] [leader]`.
Only the on/off text is clickable. Aggressor/puller strategies appear red;
other strategies appear green. Header content can widen the panel to reserve
space for the right-aligned version.
The addon version appears as a small right-aligned label just below the top border
and follows the panel width as it resizes.

Personal settings live under `ui.status_panel` in `settings/players/<character>/main.json`.
They are loaded directly from that global character file, regardless of namespace
main overrides. Defaults live in `lib/ux/status-config.lua`; omitted properties
use those defaults. Mouse resizing is not implemented yet.

## Inline colors

The default and compact tracking sets display known target jobs beside the
target name, for example `WAR3` or `WAR99/SAM59`. Unknown job information is
omitted. The panel helper `job_string(mob)` formats the known `main_job`,
`main_job_level`, `sub_job`, and `sub_job_level` fields; it returns nil when the
main job is unknown and omits levels that are unknown. It does not discover jobs.
For a separate tracking row, use:

```json
{"name": "Target job", "expression": "job_string(cursor)"}
```

Tracking names and values support Windower's `\cs(r,g,b)` color codes and
`\cr` reset. RGB components range from 0 to 255. For a static JSON value:

```json
{
  "name": "Note",
  "value": "\\cs(255,215,0)Gold text\\cr"
}
```

An expression also has Lua string escaping, so it needs another level:

```json
{
  "name": "Mode",
  "expression": "'\\\\cs(255,215,0)' .. gambit.strategy .. '\\\\cr'"
}
```

Color codes do not count toward automatic width or clipping. Each displayed
line resets any remaining inline color at its end; color each array/multiline
entry explicitly. Inline bold is not supported.

## Commands

To track the current automation entry point, add an entry to your tracking set:

```json
{
  "name": "Automation",
  "expression": "gambit.entrypoint_name"
}
```

Use `gambit.entrypoint` for the stored name or `gambit.entrypoint_path` for the
source filename including `.json`. The row is omitted when its result is nil.
`gambit.entrypoint_relative` omits the owning namespace's directory prefix for
namespace files, while retaining the normal source path for global files.
Both relative display fields omit the leading `./`; the source-path fields
retain their original values.
The active event entry file has corresponding `gambit.events`,
`gambit.events_path`, `gambit.events_name`, and `gambit.events_relative` fields:

```json
{"name": "Events", "expression": "gambit.events_relative"}
```

`gambit.event_namespace` identifies the selected event file's actual namespace,
which may differ from the active `gambit.namespace` because of inheritance or
fallback. Use `gambit.event_namespace or 'global'` to display global/shipped
sources as global. Folder aliases such as `_base` retain their source spelling.

| Command | Behavior |
|---|---|
| `gbt panel` | Show visibility preference, current tracking set, and command help |
| `gbt panel help` | Show command help (`-h` and `-help` also work) |
| `gbt panel show` / `gbt panel hide` | Show/hide without changing automation |
| `gbt panel log` | Show whether recent output is enabled |
| `gbt panel theme [<name>]` | View or change the background skin and save |
| `gbt panel theme -list` | List available JSON-defined skins alphabetically |
| `gbt panel log hide` / `gbt panel log show` | Hide/show recent output and save |
| `gbt panel tracking` | Show the current tracking set |
| `gbt panel tracking -list` | List names alphabetically |
| `gbt panel tracking -set <name>` | Switch immediately and save selection |
| `gbt panel tracking -save <name> [-force]` | Copy current tracking into a named custom set, select it, and save |
| `gbt panel reset-position` | Restore default coordinates and save |
| `gbt panel reset` | Reset display preferences and select `default`; preserve custom sets and clear temporary tracking |
| `gbt panel position <x> <y>` | Set both coordinates in pixels and save |
| `gbt panel anchor [<top\|bottom> <left\|right>]` | View or set the position anchor and save |
| `gbt panel x <x>` / `gbt panel y <y>` | Set one coordinate, retaining the other |
| `gbt panel size <width> <height>` | Set both dimensions in pixels and save |
| `gbt panel font-size [<size>]` | View or set the base font size (integer 6–30) and save; alias `fontsize` |
| `gbt panel width <width>` | Set width while retaining height mode |
| `gbt panel height <height>` | Set a minimum height while retaining width |
| `gbt panel height auto` | Restore automatic height based on tracking/history |
| `gbt panel reload` | Reread panel JSON and apply without reloading actions or the addon |

Visibility, tracking selection, and completed title drags save automatically.
`tracking -save` includes temporary tracking rows and copies referenced sets into
independent rows, preserving expressions rather than their displayed results.
If the name already exists, saving reports a warning and requires `-force` to overwrite it. Built-in names remain protected, including with `-force`. Successful saves activate the saved set.
Edit the saved set under `ui.status_panel.tracking.sets` in your character's
global `main.json`, then use `gbt panel reload` to apply your changes.
Recent output visibility is stored as `show_log` (default `true`). Hiding the log
shrinks the panel toward its configured minimum height. History continues collecting
while hidden, and reappears when shown. Chat output is unaffected.
Dragging writes once on release, not on every movement. Saves preserve unrelated
main settings and the default namespace preference; normal configuration saves
preserve the personal UI section. After editing JSON manually, run `gbt panel
reload` before changing panel preferences. Invalid configuration or an unknown
set reports an error and retains the existing panel.

## Configuration

Merge this `ui` section into your existing global character main configuration:

```json
{
  "ui": {
    "status_panel": {
      "tracking": {
        "current": "custom",
        "sets": {
          "custom": [
            {
              "name": "Automation",
              "expression": [
                "\"Actions: \" .. color_text(format(\"%s (%s namespace)\", gambit.entrypoint_relative, gambit.namespace or \"global\"), 100,235,130)",
                "\"Events: \" .. color_text(format(\"%s (%s namespace)\", gambit.events_relative, gambit.event_namespace or \"global\"), 100,235,130)",
                "\"Target: \" .. color_mob(cursor) .. (cursor and cursor.valid_target and format(\" (%s / %s)\", color_number(cursor.id), color_number(format(\"%03X\", cursor.index))) or \"\")"
              ]
            },
            {
              "name": "Skillchain",
              "show_when": "party_weapon_skill and party_weapon_skill.name",
              "expression": [
                "format('%s%s%s (~%ss)', color_element(party_weapon_skill.skill or party_weapon_skill), skillchain and skillchain.name and (' → ' .. color_skillchain(skillchain)) or '', bt and (' → ' .. color_mob(bt)) or '', color_number(format('%.1f', (skillchain or party_weapon_skill).lifetime)))"
              ]
            },
            {
              "name": "Spell",
              "show_when": "gambit.last_spell and gambit.last_spell.name and (gambit.last_spell.status == 'casting' or gambit.last_spell.age < 5)",
              "expression": [
                "format('%s%s (%s)', color_element(gambit.last_spell), gambit.last_spell.target and gambit.last_spell.target.name and (' → ' .. color_mob(gambit.last_spell.target)) or '', color_status(gambit.last_spell.status))"
              ]
            },
            {
              "name": "Job Ability",
              "show_when": "gambit.last_ability and gambit.last_ability.name and gambit.last_ability.age < 5",
              "expression": [
                "format('%s%s', color_element(gambit.last_ability), gambit.last_ability.target and gambit.last_ability.target.name and (' → ' .. color_mob(gambit.last_ability.target)) or '')"
              ]
            }
          ]
        }
      }
    }
  }
}
```

Each named set is an array of entries. Names are case-sensitive. `value` accepts
a string displayed inline with the name, or an array of display lines below
the heading (even a one-element array). A `format` array produces an inline
formatted value; its first element is a literal format string and each remaining
element is an argument expression. Expressions can also return arrays: each
element appears on its own indented line under the entry heading. Automatic
height and subsequent rows reflow as the
array length changes. Switching sets rebuilds tracking rows and
panel height, retaining placement, width, and recent output. Empty sets show only
the automation toggle and log.


### Stock and custom tracking sets

Gambit owns every set defined in its stock configuration, including `default`,
`compact`, `none`, and content-specific sets such as Nyzul and Sortie. Their definitions always come from Gambit. Saved copies
under these names are ignored and removed the next time panel preferences are
saved. The selected name (`tracking.current`) is still saved.

Custom sets are merged with the stock sets in memory and saved normally. Use a
unique name such as `custom` to keep your own version of the display. The example
above copies the current stock `default` definition into a custom set, including its
conditional rows and inline colors. Select it with `gbt panel tracking -set custom`.
To use the built-in display instead, select `default`; you do not need to copy its
definition into your settings. Old single-array tracking settings also fall back
to the current stock default.

`gbt panel reset` resets display preferences, selects `default`, clears temporary
tracking, and saves. It preserves all custom tracking set definitions. Move any
personal edits saved under a stock name to a custom name before your next panel
preference save if you want to retain them.

Coordinates must be nonnegative integers; width is 180–2000, font size 6–30,
history lines 0–100, and refresh interval 0.1–60 seconds. Bounds errors reject the
configuration rather than silently changing it.

### Branched tracking supplements

A tracking entry can expose a set of named, mutually exclusive branches. The
panel renders the branch `short_name` values as a clickable selector and expands
only the selected branch's entries. `default_branch` is used until the user
chooses another branch:

```json
{
  "id": "sortie",
  "name": "Sortie Objectives",
  "default_branch": "a",
  "branches": {
    "a": {
      "name": "Sector A Objectives",
      "short_name": "A",
      "entries": [{"references": "sortie_a"}]
    },
    "b": {
      "name": "Sector B Objectives",
      "short_name": "B",
      "entries": [{"references": "sortie_b"}]
    }
  }
}
```

Branch choices are session state: they survive action and event reloads but are
cleared on zoning. A content integration may also select a branch explicitly
with `setPanelTrackingSupplement('sortie', true, {branch='b'})`; an explicit
selection takes precedence over session state. Gambit ships a reusable Sortie
supplement and zone-lifecycle event file, but does not import them globally by
default because the full checklist occupies substantial panel space. The
`sortie/_a`, `_b`, `_c`, and `_d` namespaces explicitly import their respective
stock checklists instead.

`position`, `x`, or `y` without arguments reports the current position.
Coordinates are pixel offsets inward from the selected window edges, not relative
movements. The default anchor is `top left`. For example:

```text
gbt panel anchor top right
gbt panel position 30 150
```

This keeps the panel's right edge 30 pixels from the window's right edge and its
top edge 150 pixels down. Automatic width grows leftward when right-anchored;
automatic height grows upward when bottom-anchored. Window-size changes are
picked up on refresh. Dragging saves offsets relative to the selected edges.
Changing anchors retains the numeric offsets, so the panel moves to the selected
corner. Anchors persist as `anchor: {"vertical":"top","horizontal":"right"}`
under `ui.status_panel`. Unspecified components default to `top` and `left`.
Updates do not rebuild tracking rows or discard history or temporary tracking.

An optional `height` sets minimum height (80–2000 pixels); omit it for automatic
height. `size`, `width`, or `height` without arguments reports the current size.
Changes apply live, preserve history and position, and persist per character.
The panel expands to fit tracking rows and configured log rows, then shrinks back
toward the configured minimum when content needs less room. These automatic
height changes do not modify or save the configured height.
While logging is enabled, the displayed width is at
least 600 pixels. This minimum does not change the configured or saved width;
hiding the log restores that width. Widening/narrowing changes the
horizontal clipping limit. This does not change font size or history capacity.

Tracking headings and values can widen the panel beyond its configured width
and the logging minimum. Each refresh sizes to the longest visible tracking
line, including value indentation, using the same font metrics as clipping.
Segoe UI uses per-character regular/bold width tables; Consolas uses a fixed
advance. Measurements are cached per label until text or font settings change,
with conservative widths for unsupported characters and a small layout margin.
Multiline values use their longest line; nil entries contribute no
width. The panel shrinks toward its minimum when tracking content becomes
shorter. Log text never drives automatic width. These width changes do not
modify saved settings.

Formats and expressions use the ordinary action expression compiler and a fresh
temporary context per entry. A normal-entry `format` uses the same layout as a
checklist-item format:

```json
{
  "name": "Target",
  "format": [
    "%s → %s",
    "color_mob(bt)",
    "color_number(bt.distance)"
  ]
}
```

The first element is passed literally to Lua's `string.format`; remaining
elements evaluate in order and supply its arguments. A format-string-only array
is valid. `format` takes precedence over `expression` and `value`. Structural
`references` expansion and `checklist` entries take precedence over all three.
Invalid argument expressions or format mismatches display `[error]`.

Every resolved entry may also declare `show_when` independently of its display
method. A string evaluates one visibility expression; an array evaluates in
order and requires every expression to be truthy:

```json
{
  "name": "Target",
  "show_when": ["bt", "bt.hpp > 0"],
  "format": ["%s → %s", "color_mob(bt)", "color_number(bt.distance)"]
}
```

Missing or `null` `show_when` is visible by default. An empty array is also
visible. Expressions short-circuit at the first false or nil result. A hidden
entry reserves no panel space and its format, expression, value, or checklist
is not evaluated. This makes the visibility condition appropriate for guarding
display expressions whose inputs may not exist yet. Conditions reevaluate on
each panel refresh, so rows reappear and the panel reflows when they become true.
Use the expression strings `"true"` or `"false"` for explicit constant behavior.

Visibility compilation/runtime failures show the entry with `[error]` rather
than silently hiding a broken configuration. An unavailable evaluation context
similarly shows `[unavailable]` and is retried. `show_when` applies to checklist
entries as a whole; hidden checklists have no visible or clickable controls.
Reference declarations remain structural, so visibility belongs on the resolved
entries inside the referenced set.

A string expression returning a scalar displays inline with
its heading, for example `Strategy: leader`. An array evaluates each expression
independently and displays its results below the heading, including when the
array has only one expression. An expression returning an array expands into
one line per element and uses vertical layout even for a string expression.
Nil results are omitted; an empty result array has no visible rows.
Set `"show_count": true` to append the number of list items to the heading.
A single expression can return a count as its second result. A count of zero
omits the suffix, even when the list contains a status message.
An expression takes precedence over a static value even when
returning `false` or `nil`. A `nil` value hides both the heading and value and
reserves no rows; the entry reappears when its value becomes non-nil. `false`
continues to display normally. Updates occur every half second by default. Use short,
non-yielding expressions without side effects; these are Lua code, not sandboxed
formulas. Temporary contexts do not replace the active automation context.

Syntax/runtime failures display `[error]` on the affected entry and stop retrying
it until panel recreation (switch sets or run `gbt panel reload`). Unavailable contexts display
`[unavailable]` and are retried. Failures do not quarantine automation actions or
produce repeated chat errors.

## Attached waypoint sidecar

The panel may display a directional waypoint as a separate attached element.
It shows the waypoint name, arrow, and optional distance without consuming a
tracking row or changing the panel's size. A right-anchored panel places it to
the left; a left-anchored panel places it to the right. Moving or dynamically
resizing the panel keeps the sidecar attached. The sidecar uses the same themed
background as the main panel so it remains legible over bright game scenes.
The arrow is relative to the player's current heading: straight ahead points
up, a point directly to the right points right, and a point behind points down.

```json
{
  "waypoint": {
    "name": "Next waypoint",
    "zone": 77,
    "x": 500.0,
    "y": -120.0,
    "near": 10,
    "mid": 30,
    "far": 150,
    "show_distance": true,
    "distance_format": "%.1f yalms",
    "size": 32
  }
}
```

`zone` is a numeric zone ID or an exact English zone name. The entry is hidden
outside that zone. `x` and `y` are the destination's map coordinates. As an
alternative, `mob_id` or `mob_name` tracks a live entity and refreshes its
position on every panel update:

```json
{
  "waypoint": {
    "name": "Rune of Transfer",
    "zone": 77,
    "mob_name": "Rune of Transfer",
    "near": 10,
    "mid": 30
  }
}
```

When both selectors are present, `mob_id` is attempted first and `mob_name` is
the fallback. A supplied `x`/`y` pair is the final fallback if the entity is not
currently available. This permits a stable last-known or expected position
without preventing live tracking. At least one complete coordinate pair or mob
selector is required.

After a live entity has been resolved once, the panel remembers its last known
coordinates and entity ID. If direct targeting data becomes unavailable, a
fresh same-zone position received from another Gambit instance over IPC is used
as a known position and retains the normal range color. This permits party
members that broadcast their own positions to remain trackable beyond normal
targeting range. Position broadcasts include a five-second heartbeat so a
stationary character remains fresh. A name-based waypoint gains this behavior
after resolving once and learning the entity ID.

If neither live nor fresh same-zone IPC data is available, the arrow continues
to point toward the remembered coordinates in gray. Entity records explicitly
marked as invalid targets are not treated as current even if Windower still
exposes their stale coordinates. A configured `x`/`y` fallback behaves like a
last-known position. A dynamic waypoint that has never resolved and has no
coordinate fallback remains hidden because it has no meaningful direction to
display.

Horizontal
distance at or below `near` uses the green indicator; distance at or below
`mid` uses yellow; greater distance uses red. `near` defaults to 10 and `mid`
defaults to 30. A fixed-coordinate waypoint remains visible at any distance so
it can always guide the player back to that point. For a live `mob_id` or
`mob_name` waypoint, `far` remains available as the third configured range and
must be at least `mid`; a resolved entity remains red beyond `mid`, including
beyond `far`. Gray is reserved for an entity whose current position cannot be
resolved and whose last known coordinates are being displayed.

`show_distance` defaults to true. When enabled, `distance_format` receives the
numeric distance through `string.format` and defaults to `"%.1f yalms"`.
Indicator `size` defaults to 32 pixels and accepts integers from 16 through 64.
The supplied artwork uses 32 directional frames, giving 11.25-degree bearing
steps.

## Panel expression color helpers

Tracking expressions have additional helpers, available only during panel
evaluation:

| Helper | Result |
|---|---|
| `color_text(text, r, g, b)` | Wrap text in RGB color markup; components are integers from 0 to 255 |
| `color_mob(mobOrName)` | Color a live mob's name by state, or a string such as `color_mob('Amarok')` in the unengaged-monster color; unavailable/invalid mob objects return gray `--` |
| `color_skillchain(chain)` | Color a skillchain name or an object's `name`; missing names return gray `--` |
| `color_element(object)` | Color an object's `name` using its `element`; missing/invalid elements leave the name unchanged |
| `color_number(value)` | Color a number or preformatted numeric string in pale gold |
| `color_status(status)` | Casting in pending gold, interrupted in red, completed in green; unknown statuses use body color |
| `color_item(text)` | Item text in RGB `188, 241, 114` |
| `color_ki(text)` | Key-item text in RGB `179, 154, 255` |
| `color_latest(text)` | Color text using the most recent color chosen by either helper above |

Players outside your party/alliance are white; party/alliance players are
turquoise. Monsters and pets are light gold when not engaged and red when
engaged. Engaged monsters/pets with an outside claim that cannot be shared are
magenta, using Gambit's claim-sharing helper (including its shared-content
exceptions). NPCs and other valid targets (including trusts) are green. Player and
monster/pet classifications take precedence over the broad NPC flag. Invalid
targets remain gray `--`. Dead targets use gray regardless of type or membership.
These colors use the panel theme palette.

```json
{
  "name": "Target",
  "expression": "color_mob(cursor) .. (cursor and cursor.valid_target and color_latest(format(' (%d / %03X)', cursor.id, cursor.index)) or '')"
}
```

`color_element` accepts Windower's numeric element IDs (0–7) or English element
names, case-insensitively: Fire, Ice, Wind, Earth, Lightning, Water, Light, Dark.
It works with spells, abilities, weapon skills, and event objects carrying those
fields. Physical, None, and unsupported elements pass the name through without
adding markup or changing `color_latest`. Nil input or a missing name returns
nil. For example: `color_element(event)`.

Color helpers update `color_latest` when they apply a color. Format numbers before coloring when
needed, for example `color_number(format('%.1f', remaining))`. Palette entries
`number`, `status_pending`, `status_interrupted`, and `status_completed` are in
`lib/ux/theme.lua`. Stock tracking uses these for its countdown and spell status.

Each expression starts with a fresh latest color, including each element of an
expression array. Before a color has been chosen, `color_latest` uses the body
color. Every helper closes its color markup with a reset. The expression above
colors the target name first, then uses `color_latest` for its supplemental IDs.
Tracking examples generally use expressions rather than local declarations or
explicit return statements.

`color_skillchain` recognizes names case-insensitively and displays the canonical
English name. Level 1 chains use their element's color; multi-element chains
use a single color calculated by averaging their elements' RGB values, rounded
to the nearest integer. Light and Radiance additionally blend toward white until
their darkest RGB channel reaches 220, preserving their tint while brightening
the name. Decorated names and blended colors are computed once when the module
loads, using the shared skillchain-element mapping and the
same palette as `color_element`. `color_latest` receives that same blended
color. Unknown names retain their
text in the normal body color. The stock skillchain row uses this automatically.

| Skillchain | Elements blended |
|---|---|
| Liquefaction | Fire |
| Induration | Ice |
| Detonation | Wind |
| Scission | Earth |
| Impaction | Lightning |
| Reverberation | Water |
| Transfixion | Light |
| Compression | Dark |
| Fusion | Fire, Light |
| Fragmentation | Wind, Lightning |
| Distortion | Ice, Water |
| Gravitation | Earth, Dark |
| Light / Radiance | Fire, Wind, Lightning, Light |
| Darkness / Umbra | Earth, Ice, Water, Dark |

## Include another tracking set

A tracking entry with `references` is replaced on screen by all rows from that
named tracking set, in their existing order. For example, this set displays the
built-in `compact` rows first, followed by a checklist:

```json
{
  "ui": {
    "status_panel": {
      "tracking": {
        "current": "objectives",
        "sets": {
          "objectives": [
            {"references": "compact"},
            {
              "id": "sortie_a",
              "name": "Objectives",
              "checklist": [{"id": "key_a", "text": "Open any unlocked #A gate"}]
            }
          ]
        }
      }
    }
  }
}
```

References work in saved sets and arrays passed to `setPanelTracking`, including
append mode. They can name stock or custom sets and can be nested. `none` inserts
no rows. Missing sets and circular references produce configuration errors.
When `references` is present, the entry's other fields are ignored; it does not
need a `name`. The reference itself is saved, so changes to the referenced set
are picked up when the panel is reconfigured or reloaded.

## Objective checklists

Add a checklist entry to a custom tracking set to display clickable objectives:

```json
{
  "ui": {
    "status_panel": {
      "tracking": {
        "current": "sortie",
        "sets": {
          "sortie": [
            {
              "id": "sortie_a",
              "name": "Objectives",
              "checklist": [
                {"id": "kill_5_abject", "text": "Kill 5 abject mobs"},
                {"text": "Kill 5 more abject mobs"}
              ]
            }
          ]
        }
      }
    }
  }
}
```

Each objective appears below its heading with an unchecked box or a green check.
The icons use shared 32×32 PNG assets in `content/ui/checklist`, displayed at a
size proportional to the panel font. Each row retains its own image instance;
its texture changes only when the completion state changes.
Click anywhere on its row to toggle it. The objective text turns gold while the
pointer is over its icon or row. A checklist takes precedence over both
`expression` and `value`; those fields are ignored when `checklist` is present.
An empty checklist hides the entry, including its heading.

The checklist requires an `id`. Each item requires `format`, a string `expression`, or single-line `text` and may
provide an `id`; omitted IDs become `objective_1`, `objective_2`, and so on using
their position in the array. Explicit item IDs remain stable when you reorder
objectives. IDs start with a letter or underscore and contain only letters,
digits, underscores, or hyphens. Item IDs must be unique within their checklist.

State is read from `vars.panel.<checklist-id>.<item-id>`. Nil or false means
pending; any truthy Lua value means complete (including zero). For example,
automation actions can mark or reset the objectives above with:

```lua
checklistSet('sortie_a', 'kill_5_abject', true)
checklistSet('sortie_a', 'objective_2', false)
checklistGet('sortie_a', 'kill_5_abject') -- true or false
```

These helpers always use shared automation checklist state, including when called
from event handlers or actions with scoped variables. `checklistSet` stores and
returns a boolean using Lua truthiness: nil and false become false; everything
else (including zero and empty strings) becomes true. `checklistGet` returns a
boolean, with missing items returning false. They do not require the checklist
to be currently displayed. Direct variable access remains available at the path
above; event handlers can use `setVarGlobal` for that lower-level interface.

Code-driven changes appear on the next panel refresh; clicks refresh immediately.

Set `"persistent": true` on a checklist entry to keep its manually toggled
state across action, event, and namespace reloads. Persistent state remains
in memory only: it resets when zoning or unloading Gambit, and is not written
to settings. Automatic `checked_when` rows continue to derive their state live.
Persistent manual values are available to expressions under
`session.panel_checklists.<checklist-id>.<item-id>`.

### Automatically checked objectives

Checklist labels accept `format`, `expression`, or `text`, in that order of precedence. A `format` array starts with a literal format string; remaining entries are argument expressions. Keep static text directly in the format string:

```json
{
  "id": "tooth",
  "format": [
    "%s: %s (E-6, Conflux #07)",
    "color_ki('Steaming Cerberus Tongue (KI)')",
    "color_mob('Amarok')"
  ],
  "checked_when": ["findKeyItem('steaming cerberus tongue')"]
}
```

Arguments evaluate in order and each supplies one value to Lua's `string.format`. A format-string-only array is also supported. Argument expressions compile when rows are built, reevaluate on refresh, and share `color_latest` within the same item. Invalid expressions or format mismatches show `[error]`.

Alternatively, use a single panel `expression`. It takes precedence over `text` when both are present. Expressions compile when rows are built and reevaluate on refresh, with all panel color helpers available:

```json
{
  "id": "tooth",
  "expression": "color_ki('Chipped sandworm tooth')",
  "checked_when": ["findKeyItem('chipped sandworm tooth')"]
}
```

Checklist labels may contain explicit newlines. Multiline items receive a
matching click area, their indicator is vertically centered, and subsequent
items move down accordingly. Tabs are normalized to four spaces before
measurement and display, so these produce the same layout:

```json
{"text": "Hello\n\tworld"}
```

```json
{"text": "Hello\n    world"}
```

This applies to labels produced by `text`, `format`, and `expression`. Line
breaks are explicit; the panel does not automatically wrap checklist text. A
nil expression result gives an empty label, while evaluation/compilation errors
show `[error]`. Label expressions do not change click behavior: only
`checked_when` makes an item condition-controlled.

Add `checked_when` to an individual checklist item to derive its check mark from conditions instead of manual state:

```json
{
  "id": "abyssea_items",
  "name": "Abyssea key items",
  "checklist": [
    {
      "id": "sandworm_tooth",
      "text": "Chipped sandworm tooth",
      "checked_when": ["findKeyItem('chipped sandworm tooth')"]
    },
    {
      "id": "both_pieces",
      "text": "Both sandworm pieces",
      "checked_when": [
        "findKeyItem('chipped sandworm tooth')",
        "findKeyItem('sodden sandworm husk')"
      ]
    }
  ]
}
```

Every expression must return a truthy Lua value. Conditions run in order and stop at the first false/nil result or error. They compile when tracking rows are built and reevaluate on panel refresh, so consuming an item unchecks the objective again. An empty condition array is always checked. Invalid expressions or unavailable context leave the objective unchecked.

Condition-controlled rows do not toggle on click or show the clickable hover highlight. Their displayed state overrides the manual checklist variable without writing to it; `checklistSet`/`checklistGet` continue to manage manual state. Omit `checked_when` to retain normal clickable behavior. Manual rows use square checkbox icons, while condition-controlled rows use circular status indicators, making user-owned and automatically observed state visually distinct.

Use `findItem('item name')` for ordinary inventory items or `findKeyItem('key item name')` for owned key items. Both can return a resource/item table as a truthy condition. These lookups do not consume the item.
Sets with the same checklist and item IDs share state. Switching tracking sets or
changing panel preferences does not clear that state. Completion is runtime
variable state, not a saved panel preference; initialize or reset it through
variables/actions when starting a new run. Reloading automation settings may
reset it along with other automation variables unless the checklist declares
`"persistent": true`.

## Temporary tracking from actions

### Most recently used job ability

Actions and tracking expressions can read `gambit.last_ability`, which is nil
until a completed self job-ability event is observed. It contains `id`, `name`,
and `time` (the `os.clock()` timestamp, in seconds). Manual abilities are included;
other players' abilities, spells, and weapon skills do not replace it. It clears
on logout or addon reload, and remains available through settings reloads.
Context values are snapshots; a fresh context sees the latest observed ability.

For a tracking entry that stays hidden until an ability has been used:

```json
{ "name": "Last ability", "expression": ["gambit.last_ability and gambit.last_ability.name"] }
```

An action can test elapsed time with
`gambit.last_ability and time - gambit.last_ability.time < 5`.

`gambit.last_spell` provides `id`, `name`, `time`, `age`, and `status` for your
most recent spell, including manual casting. Cast start creates a record with
`status='casting'`; completion changes it to `'completed'`, and interruption
changes it to `'interrupted'`. `time` is refreshed on each transition and `age`
is seconds since that transition, calculated when the context is created.
Completion can also create a record if the start event was not observed.
Spell and ability records are independent and have the same lifetime and
snapshot behavior. For example:

```json
{ "name": "Last spell", "expression": ["gambit.last_spell and gambit.last_spell.name"] }
```

Both `gambit.last_spell.target` and `gambit.last_ability.target` contain `id`,
`name`, and `index`. Spell targets are captured at cast start and refreshed on
completion; interruption retains the cast-start target. Ability targets are
captured at completion. The ID remains available if the target cannot be resolved; `name`
and `index` are then nil. The target itself is nil if no target ID is available.
For area spells or abilities this is the first target reported in the result packet, rather
than a list of everyone affected. These are recorded details, not a live entity.

### Configure tracking rows

Use `setPanelTrackingDefault(name)` in a loading action to suggest a named
tracking set without saving it. It returns false if temporary rows are
already active. A later `setPanelTracking` can still replace the default.
The first role default wins when multiple roles suggest a layout.

Use `setPanelTracking(entries)` in an action to replace the displayed tracking
rows. Pass an array with the same entry schema as a single configured tracking
set; no set name or `sets` wrapper is needed. For example, in an action file:

```json
{
  "vars": {
    "panel_tracking": [
      { "name": "Strategy", "expression": ["gambit.strategy"] },
      { "name": "Phase", "value": "Preparing" }
    ]
  },
  "loading": [
    { "commands": ["setPanelTracking(vars.panel_tracking)"] }
  ]
}
```

The function returns `true` on success. Invalid entries raise an action error
and leave the existing panel intact. Entry expressions use a fresh panel context,
as ordinary configured tracking does, rather than capturing the calling action's
local variables or parameters.

Pass `true` as the second argument to append after the currently active rows:
`setPanelTracking(vars.panel_tracking, true)`. This extends an existing temporary
override when present, or the selected configured set otherwise. Repeated calls
append again, so use a loading or one-time action to avoid duplicate rows.
Omitting the argument or passing `false` replaces tracking as usual. Appending
an empty array leaves the rows unchanged; passing `nil` restores configured
tracking regardless of the append flag. Appended rows remain temporary.

Named tracking supplements are independent of the configured or temporary base
rows. `setPanelTrackingSupplement(name, true)` appends a stock tracking set, and
passing `false` removes only that supplement. This allows content integrations
such as Nyzul to add zone-scoped information without replacing a namespace's
own panel layout. Action reloads, including namespace switches and
`gbt actions -load`, clear supplements before loading actions run. Settings-only
reloads and ordinary panel reconfiguration retain them.

`setPanelTracking({})` clears tracking rows; `setPanelTracking(nil)` restores the
selected configured set. Overrides do not change that selection, its saved
entries, position, or log history. Later preference saves do not persist the
override. Action reloads, explicit panel/addon reloads, selecting a tracking
set, or `setPanelTracking(nil)` restore configured tracking. Settings-only
reloads retain temporary tracking. Display
reconfiguration, including size, theme, visibility, log visibility, and position
changes, retains the temporary rows.

#### Party aggro supplement

Add the `gambit:panel/aggro` import to your action file's `imports` array:

```json
{
  "imports": ["gambit:panel/aggro"]
}
```

The **Party Aggro** section refreshes with the panel. Its heading shows the count
when mobs are listed. With enhanced acquisition filtering active, it uses the
same tracked mobs as `//gbt aggrolist`.
The arrow points to the last observed target of a mob's
hostile action. A `?` means Gambit has no recent target evidence. The row also
shows the evidence source, claim owner, distance in yalms, and time left on
recorded evidence when available.

When the acquisition filter is off in a regular zone, the panel previews locally
visible, engaged mobs with a party or shared claim. In shared-claim activities,
such as battlefields, visible engaged mobs also appear before they have a claim
or an observed hit. Both previews respect your configured targeting distance
and height limit. Observed targets still appear on those rows.
`//gbt aggrolist` continues to show all tracked aggro.
Enhanced aggro defaults to on. Use `//gbt config -ea on` if the character's
saved setting is off. To toggle the section from
actions, use `setPanelTrackingSupplement('aggro', true)` to show it and
`setPanelTrackingSupplement('aggro', false)` to remove it.

### Configure the waypoint sidecar

Use `setPanelWaypoint(waypoint)` to temporarily replace the waypoint configured
under `ui.status_panel.waypoint`. It accepts the same object shown above and
returns `true` on success:

```json
{
  "loading": [
    {
      "commands": [
        "setPanelWaypoint({name='Exit', zone=77, x=500, y=-120, near=10, mid=30})"
      ]
    }
  ]
}
```

`setPanelWaypoint(nil)` restores the saved waypoint, or removes the sidecar if
none is configured. Temporary waypoint data is not written to panel preferences.
Theme, size, position, visibility, tracking changes, settings-only reloads,
and event settings reloads retain it. A dynamic waypoint's last known position
is also retained while the panel is rebuilt. Action reloads, explicit panel
settings reload, `gbt panel reset`, waypoint replacement, and
`setPanelWaypoint(nil)` clear or replace the temporary state.

## Shared appearance and log text

### Background skins

Use `gbt panel theme ffxi` for the blue-violet textured skin with silver horizontal
trim and open sides. Its retained `content/ui/ffxi/center.png` is 300 by 400 pixels;
the redundant full-resolution source has been removed.
The six-pixel top and bottom borders stay fixed, and the center fills the width.
The center uses a fixed 400-pixel texture height to keep the
horizontal lines about 4–5 pixels apart as the panel resizes. Adjust
`texture_height` in the theme registry to tune spacing (larger means wider).
Run `content/ui/ffxi/generate.ps1` to normalize the center resolution and rebuild
the 580-by-300 preview using the retained center and top/bottom border assets.
The renderer stretches the center horizontally and repeats it vertically;
resolution changes do not alter the configured line spacing.

Use `gbt panel theme ff8` for the gray FF8-style bevel/gradient skin, or
`gbt panel theme ff7` for the blue gradient and silver frame extracted from
`content/ffvii-narrow.png`. FF7 uses ten-pixel fixed corners, stretched edges, and
a stretched center. Its transparent outer margins are trimmed while corner
transparency is preserved. Assets and a repeatable extraction script live in
`content/ui/ff7/`; the original image remains unchanged. Use
`gbt panel theme solid` for the original dark background. The selection persists
as `ui.status_panel.theme`. A theme switch preserves size, placement, tracking,
and recent history. `ffxi` is the default when no theme preference is saved.

The reusable `lib/ux/background.lua` renderer supports a solid surface or nine
separate PNG pieces. The `ff8` skin uses five-pixel fixed corners, stretched edge
strips, and a single stretched center gradient. The center does not need to tile.
It is a procedural recreation of the supplied reference, not a pixel extraction.
Assets and the reproducible generator are under `content/ui/ff8/`; skin definitions
are in `content/ui/themes.json`. Existing content padding clears the five-pixel frame.
Rendering and texture filtering still need visual verification in Windower.

### Add a background theme without Lua changes

Add a named entry to `content/ui/themes.json` and put the artwork in its folder:

```json
{
  "solid": { "color": [20, 24, 32], "opacity": 220 },
  "my-skin": { "folder": "content/ui/my-skin/", "border": 8, "opacity": 255 }
}
```

Merge the entry into the existing registry to retain other skins. Each nine-slice
folder requires `center.png`. Optional frame images are `top.png`, `bottom.png`,
`left.png`, `right.png`, `top-left.png`, `top-right.png`, `bottom-left.png`, and
`bottom-right.png`. Missing edges reserve no space, so the center expands to fill
that side. Corners render only when both adjoining edges exist. Omit side images
and corners for a theme with horizontal borders only.
The pieces stretch; corner dimensions stay fixed at `border` pixels. A single
center image is supported and does not have to tile.

Names use lowercase letters, digits, hyphens, and underscores, starting with a
letter. Folders are addon-relative paths ending with `/`. Border thickness is an
integer from 1 to 100; opacity and RGB components are integers from 0 to 255.
Opacity defaults to 255. Solid entries omit `folder` and provide `color` instead.
Keep the `ffxi` entry for the default panel theme and `solid` for the plain background.

Run `gbt panel theme -list`, then `gbt panel theme my-skin`. Registry edits are
also read by `gbt panel reload`; no addon reload is required for content changes.
Malformed definitions and a missing center image reject the update, preserving the
current panel. Text style/color constants remain in `lib/ux/theme.lua`; this
registry controls background artwork only.

### Text styles

`lib/ux/theme.lua` defines reusable RGB constants (`green`, `red`, `yellow`,
`orange`, and semantic heading/body/log colors) and heading, subheading, and body
styles. The title uses the heading style; automation state and tracking names use
subheadings; values and log lines use body text. Font sizes scale from the panel's
configured `font_size`. Fonts include Unicode symbol/Japanese fallbacks.

Tracking names and values have distinct colors. Error values use red. Log lines
alternate between two contrasting body colors, with the latest line highlighted
in bright gold. When a new line arrives, the previous latest line returns to its
assigned alternating color. Fixed-height panels show the most recent lines that
fit, keeping the highlighted newest line visible whenever there is room for log
output. This improves separation without importing FFXI chat
color formatting into the panel.

Recent output observes `writeMessage` after verbosity/suppression checks and
before the addon prefix is added. Chat color codes are stripped. Non-UTF-8 text
is converted using Windower's `from_shift_jis`; already valid UTF-8 is preserved.
This handles game symbols such as the right arrow without double conversion.
See [Windower's encoding API](https://github.com/Windower/Lua/blob/dev/definitions/windower.lua).
The panel adds
no timestamp or `[gbt]` prefix; explicitly embedded message content is retained.
When recent output is enabled with at least one history row, a `Log` subheading
appears above it and the panel includes space for the heading.
History is bounded by the configured line count. Long rows are clipped, preserving
UTF-8 code-point boundaries. Column widths remain estimates rather than exact
glyph measurements: the estimate uses `font_size * 0.8` pixels per character,
with ten-pixel side padding and allowance for indented values. `print()` output and earlier startup messages are
not captured.

The reusable `lib/ux/panel.lua` surface provides labels, clickable buttons,
visibility, title dragging, and cleanup using injected Windower text/image
primitives. `log-buffer.lua` provides bounded plain-text history. The status
controller supplies Gambit-specific state, logging, and context dependencies.
