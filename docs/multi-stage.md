# Multi-stage weapon-skill participants

Multi-stage chains accept the normal party target selectors in `participants`,
`stage_participants`, stage-local `participants`, individual `on_ws` entry
participants, and the keys of `exclusions`. Existing character-name arrays remain
supported, including their explicit priority order.

```json
{
  "participants": ["WAR", "PLD"],
  "stage_participants": {
    "1": ["WAR"],
    "2": ["PLD"],
    "3": ["WAR", "PLD"]
  },
  "exclusions": {
    "COR": [1, 2],
    "Theta": [3]
  }
}
```

These fields belong in `vars.ws.multi_stage` or a selected
`vars.ws.multi_stage_settings` configuration. The example assigns opening to WAR,
the initial closer to PLD, and the next stage to WAR followed by PLD. It does not
define the weapon skills or chain itself.

Top-level `participants` defines the sequence's participant domain and resolves
against the whole party. A selected settings object inherits that list when it
does not provide its own `participants`; an explicit list in the settings object
replaces it. At this level, `"*"` means the whole party.

Every stage-level participant list resolves only within that already-resolved
domain. This applies to `stage_participants`, stage-local `participants`, and
individual `on_ws` participant lists. At these levels, `"*"` means every member
of the sequence domain in its established order—not the whole party. Other
selectors are constrained to the same domain and therefore cannot introduce a
character excluded from the overall sequence. When top-level `participants` is
omitted or genuinely empty, the whole party remains the implicit domain for
compatibility.

```json
{
  "participants": ["fighter"],
  "stage_participants": {
    "1": ["COR", "*", "~leader"]
  }
}
```

This gives eligible CORs first, appends the rest of the fighter roster, and then
removes the party leader. A COR outside the top-level fighter roster would not
be introduced by the stage selector.

## Waiting between sequences

Set `vars.ws.multi_stage.restart_delay` in seconds to hold the next opener on
the same target after a weapon skill or skillchain window closes. For example, this
plan waits two seconds.

```json
{
  "participants": ["fighter"],
  "restart_delay": 2,
  "stages": [{ "open_for": "Fusion" }]
}
```

The delay starts at natural expiry or an earlier explicit reset. If
`ws.terminal_reset.wait` clears Light II five seconds after it forms, a
two-second restart delay allows a new opener at seven seconds. Switching
plans on the same target retains the closing time. Other targets and
continuations remain eligible. An unanswered weapon skill expires after
7.75 seconds, so a two-second delay allows the next opener at 9.75 seconds.
If a skillchain forms, its window replaces the weapon skill window and the
delay applies only once.

Use `0` to disable the delay. The stock library defaults to zero. Standalone
weapon skills outside the multi-stage planner follow their own timing rules.

## Letting an opener close their own chain

Set `include_self` on the opener to let specific participants start without
waiting for another closer to build TP. For example, this four-part chain
allows anyone with SAM as their main job or subjob to count themselves as
the initial closer.

```json
{
  "participants": ["fighter"],
  "stages": [
    { "open_for": "Fusion", "include_self": ["SAM", "/SAM"] },
    { "continue_from": "Fusion", "continue_to": "Light I" },
    { "continue_from": "Light I", "continue_to": "Light II" }
  ]
}
```

The generated second stage inherits the opener's rule. An explicit stage 2
setting overrides the opener, and an individual `on_ws` entry overrides both.
Use a single selector such as `"/SAM"`, a selector list, or a boolean.
`true` allows every eligible opener and `false` disables self-counting.
The default is `false`. An empty list or an unmatched selector allows nobody.

The opener must qualify for both roles and have compatible weapon skills.
The readiness check uses current TP, before spending it on the opener.
Closing still requires enough TP in time, and another ready participant
can take the turn according to normal priority. Later stages already
allow consecutive turns.

## Recovering from a late weapon skill

Set `allow_restart` on an `open_for` stage to let the party build a chain
from a weapon skill that landed without forming one. It defaults to `false`.

```json
{
  "stages": [
    { "open_for": "Gravitation", "allow_restart": true, "include_self": ["SAM"] },
    { "continue_from": "Gravitation", "continue_to": "Fragmentation" },
    { "continue_from": "Fragmentation", "continue_to": "Distortion" },
    { "continue_from": "Distortion", "continue_to": "Fusion" },
    { "continue_from": "Fusion", "continue_to": "Gravitation" }
  ]
}
```

Fresh openings still target Gravitation. During a bare weapon skill window,
Gambit tries each distinct `continue_from` in declaration order. It uses
stage 2 participants, their known weapon skills and the usual TP threshold.
Numbered `2.x` rules apply only to the original opening. Once a fighter
reaches the threshold, the party reserves that option while the fighter
builds enough TP. When a chain forms, its normal continuation takes over.

A miss creates no new opening. If nobody can close the active weapon skill,
the usual window expiration and `restart_delay` still govern the next opener.

## Protected participants

Prefix a participant selector or character name with `!` to protect its matches
from exclusions in that list:

```json
{
  "stage_participants": {
    "3": ["!leader", "COR", "melee"]
  },
  "exclusions": {
    "WAR": [3]
  }
}
```

Here the leader remains eligible for stage 3 even when their main job is WAR.
Other WAR participants are excluded normally. Protection works in global,
stage-override, stage-local, and individual `on_ws` participant lists. It survives
rotation and generated branches, and overrides both inline `~` exclusions and
stage/substage exclusion rules. An overriding participant list replaces the
inherited list's protection while filtering and ordering within the global
membership domain.

Protection does not move a duplicate to a new position: `["melee", "!leader"]`
retains the leader's first matching position while protecting that match. It
never bypasses TP, engagement, range, or weapon-skill eligibility. Protection is
recomputed when roster or leadership changes. `!` applies only to multi-stage
participant lists; it is rejected in exclusion keys. Empty or combined forms
such as `!`, `!!leader`, and `!~leader` are invalid. Client-relative selectors
remain unsuitable for shared coordination even when protected.

## Resolution and ordering

Selectors expand in array order. Multiple members matching a job/group are
alphabetical by character name; overlaps are deduplicated. Names, jobs, groups
such as `melee`, semantic member symbols, `*`, and `~` exclusions use the existing
selector conventions, subject to the stage domain described above. For example,
`["Aidelle", "melee", "~COR"]` prefers Aidelle before other eligible melee and
removes eligible COR matches.

For shared coordination, avoid `me`, `^melee`, positional member symbols such as
`p0`, and other client-relative selectors. They can produce different lists on
different clients. Self-first and random ordering options are not used. Clients
must have consistent party/job information to agree on priority. A selector
such as `/SAM` matches only a known SAM subjob. Changing a main job or subjob
refreshes the plan.

Participant rotation runs on the expanded character list using the existing
rotation behavior. Stage exclusions then remove matching names. Exclusion keys
can match several members, and overlapping rules combine. Existing numeric stage
rules remain unchanged: for example `2` excludes all initial closing branches,
while `2.1` identifies the first branch. Stage two's local exclusion rules retain
their branch-number convention, such as `1` for its first branch.

`stage_participants["2.1"]` overrides participants for that initial closing
branch, including generated branches. An explicit manual `on_ws` entry's
participants take precedence over that override. For generated branches, the
existing order is branch override, stage-two override, stage-local participants,
then global participants. Other stages prefer explicit stage participants, then
the stage override, then the global list.

Resolution does not consume or modify a gambit action's member enumeration.
The compiler keeps a separate copy of the unresolved configuration and rebuilds
the resolved plan when the observed party roster, jobs, leadership or member
symbols change. TP, range, death and engagement remain runtime eligibility
checks; they do not reorder or recompile participants. Compiled diagnostic output
contains resolved names. Reload actions after editing the sequence configuration.

A nonempty selector list with no matches does not become an unrestricted closer.
Likewise, exclusions removing every candidate block that stage. Such lists use a
nonmatching placeholder in compiled output. A genuinely empty participant list
retains the previous behavior, including the initial readiness check's lack of a
participant restriction; it does not select an executing closer by itself.

## Shared weapon-skill capabilities

Compilation removes stage-two branches that no eligible participant can close.
An opening weapon skill is removed if none of its branches can be closed.
For generated openings, the compiler checks who can use each opening skill
and whether an eligible closer can follow it. By default this requires two
different participants. If several openings are available, Gambit can use a
later option when its closer is ready. Branch overrides such as `2.1` still
refer to the original configured numbering.
Stage 2 produces one warning only when none of its alternatives can be filled.
Other restricted stages warn when they have no eligible participants after
exclusions and capability filtering.
Warnings identify the step (such as `#2`) and its required weapon skills. Pending capability replies
do not produce a confirmed-inability warning. A generated linear chain waits for
pending replies when they may fill a required continuation. If a required
continuation cannot be filled, compilation leaves no executable weapon-skill options.
Cached evaluations do not repeat warnings. A capability update recompiles the plan.

Gambit exchanges weapon-skill IDs over IPC on addon load and login. It also
checks the local ability list for changes during the IPC sender loop and
broadcasts only changed snapshots. Use `gbt wsinfo -sync` to request a fresh
snapshot from every local instance, `-send` to broadcast yours, and `-all` to
inspect the cache. Instances must have this support loaded to respond.

Multi-stage compilation layers capability filtering onto configured participant
lists and exclusions. Each stage and stage-2 alternative keeps only characters
with at least one compatible weapon skill. Remote capabilities are compared
against the full role, independently of the compiling character's skills.
Unknown characters cannot be assigned until they advertise capabilities; an
empty advertised list confirms no available weapon skills. Capability changes
rebuild cached plans on their next evaluation. Derived exclusions stay in memory
and compiled diagnostic output; source configuration files are never rewritten.

Manual exclusions retain their existing behavior. Protected `!` participants
still override manual exclusions, but cannot override missing capabilities.
TP, range, engagement, and temporary restrictions remain runtime checks.
