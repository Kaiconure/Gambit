# Action Functions

The following functions are available for use in your actions. They are broken down by broad category, and they can all be used in both the `when` condition or in the actual action `commands` -- though some may make more sense in one versus the other.



## Blue Magic

These helpers read the current BLU or /BLU set. See [Blue Magic preparation](blue-magic.md)
for configuration and cooldown behavior.

| Function | Result |
|---|---|
| `blueMagic.active()` | Spell names in slot order, or an empty list if unavailable |
| `blueMagic.isSet('Cocoon')` | Whether the spell is currently assigned |
| `blueMagic.canSet('Cocoon')` | Whether the spell is eligible and already set or fits without removing anything |
| `blueMagic.pointCost('Cocoon')` | Point cost of a settable spell |
| `blueMagic.pointsRequired({'Cocoon', 'Blank Gaze'})` | Sum of unique spell costs, independent of level and learned status |
| `blueMagic.pointsUsed()`, `blueMagic.pointsMax()`, `blueMagic.pointsRemaining()` | Spent, maximum and free points |
| `blueMagic.slotsUsed()`, `blueMagic.slotsMax()`, `blueMagic.slotsRemaining()` | Occupied, maximum and free slots |
| `blueMagic.ready()` | Current data is available, preparation is idle and Gambit's cooldown has expired |

Numeric queries return nil when the required data is unavailable. Use
`canUseSpell` for casting conditions such as MP and recast.

## Scholar storms

`selectStorm(vars.keep_storm)` uses the spell families in `vars.storm_spells`
from `buffs/keep-storm`. It returns true and sets `member` and `spell` when
an eligible party member needs a Storm that is ready to cast. Follow it
with `useSpell(member)`. The first matching assignment takes precedence
over later assignments and the default targets, even during recast.

## Rune Fencer

The `runes` helpers read your current buff IDs, including repeated runes.
They leave `effect` and `effect_count` unchanged.

| Expression | Result |
| --- | --- |
| `runes.active()` | Fresh list of rune names in observed buff order, including duplicates |
| `runes.count()` | Total active runes |
| `runes.count('Lux')` | Number of active Lux runes |
| `runes.capacity()` | One, two, or three slots starting at RUN levels 5, 35, and 65. Uses the subjob level for /RUN and returns zero without access. |
| `runes.full()` | True when the character has rune slots and all are occupied |
| `runes.next({'Lux', 'Lux', 'Tenebrae'})` | First missing rune, also saved as `next_rune`. Clears the selection and returns nil if satisfied, invalid or unavailable. |
| `runes.forResistance('Fire')` | `'Unda'`, the rune that resists fire. Unknown elements return nil. |

Rune and element names are case insensitive. A string or one-element list
requests a full stack of that rune. Longer lists specify counts in preference
order, truncated to capacity. For example, at two slots the list above asks
for two Lux. At three slots, `{'Lux', 'Tenebrae'}` maintains one of each and
leaves the third slot unspecified. Matching ignores buff order. Each check
uses the observed stack again after a rune is consumed, replaced or expires.

The stock `buffs/keep-runes` import selects a rune and checks ability readiness
before use. For a custom rule, use the same guard.

```lua
runes.next(vars.keep_runes.runes) and canUseAbility(next_rune)
```

See [RUN maintenance settings](extending-base-cheatsheet.md#configure-rune-fencer-buffs)
for examples. The [Rune Fencer guide](https://www.ffxiah.com/forum/topic/37086/endeavoring-to-awaken-a-guide-to-rune-fencer/189/)
describes rune capacity and elemental resistances.

## Bard songs

These queries read the [song tracker](bard.md#tracking-songs-and-tiers).
Names and families are case insensitive. Unknown tiers count toward the
family total. Queries for a specific spell require an observed or inferred name.

| Expression | Result |
| --- | --- |
| `activeSongs(me)` | Snapshot array with family, status ID, name, tier, caster ID, confidence, remaining seconds and estimated flag. The `display_only` flag marks fallback predictions from an instrument or other songs. Unknown fields are nil. |
| `hasSong(member, 'Valor Minuet V')` | Whether the specific song is tracked |
| `songCount(member, 'Minuet')` | Number of Minuets. Omit the family to count all songs. |
| `songTier(member, 'March')` | Highest known tier in Gambit's spell ordering, or nil |
| `songRemaining(me, 'Victory March')` | Shortest matching timer in seconds, or nil if missing or unknown |
| `songNeedsUpgrade(me, 'best:Minuet')` | Whether the highest known tier falls below the resolved choice |
| `songSlotsAvailable(me)` | Free slots estimated from max_songs and Clarion Call |
| `songWillReplace(me)` | Song record with the shortest timer at capacity, or nil for a free slot, unknown timers or a tie |
| `needsSong(me, name, songs[, mode])` | Stock selection decision for a resolved song list. Use `'pianissimo'` for the targeted Miracle Cheer cast-order check described in [Bard](bard.md). |

## Time of day

`is_day` is true from 06:00 through 17:59 Vana'diel time. `is_night` is true
from 18:00 through 05:59. Both are false when game time is unavailable.

## Sending commands to other clients

`send(command [, targets])`, `sendParty(command [, targets])`, and
`sendZone(command [, targets])` run a Windower command on logged-in local clients
running Gambit. `send` covers all such clients, `sendParty` covers your
current party, and `sendZone` covers clients in your current zone.

Targets can be a character name, a selector, or an array of names and
selectors. Jobs, groups such as `mages`, and `leader` are evaluated on the
receiving client. Party slots `p0` through `p5` refer to the sender's roster.
The `primary_tank` and `primary_healer` selectors use the sender's
`findPrimaryTank()` and `findPrimaryHealer()` results.
Use `~me` to exclude the sending character. A selector list
containing only exclusions starts with everyone in the domain. Use a single
command argument, or pass `nil` as the second argument, to include everyone in
the domain. An empty selector array sends nothing.

`party`, `alliance`, and `zone` select the sender's party, alliance (including
their party), and zone. The send function's scope still limits delivery.
Update receiving Gambit clients to use these selectors with sends.

```lua
sendParty('gbt config -strat nearest', '~me')
sendZone('gbt config -d 20', {'mages', '~me'})
sendParty('gbt show')
send('gbt show', {'alliance', '~party'})
sendZone('gbt show', 'alliance')
```

Send predicates receive `recipient.x`, `y`, `z`, and horizontal `distance`
when position data is available. `has_position` indicates usable coordinates,
and `position_source` is `"windower"` or `"ipc"`. IPC can supply a same-zone
position up to 10 seconds old even outside targeting range. `has_mob_data`
indicates a local Windower record, and `valid_target` indicates whether the
client can target the recipient. Guard distance comparisons when the position
may be unknown.

The same position fields and IPC fallback apply to `findPlayer`, player results
from `findByName`, and party and alliance member searches. An IPC-only player
can match a position expression while remaining ineligible for targeting.

An optional third argument filters recipients using an expression string or
an array of conditions. All conditions in an array must pass. The sender
evaluates the filter using its action context, with `recipient` set to the
candidate. Filtered sends use the live Gambit IPC roster, refreshed by
heartbeats. A newly joined client becomes eligible when its presence arrives.
For an out-of-zone recipient, `has_mob_data`, `valid_target`, and
`is_participant` are false and `distance` is nil. When known, recipients
include `main_job`, `main_job_level`, `sub_job`, `sub_job_level`, and
`weapon_skill_ids`. Those fields can be used for out-of-zone recipients too.

```lua
sendParty('gbt config -strat nearest', '~me', {
    'recipient.distance and recipient.distance <= 15',
    'recipient.main_job_level and recipient.main_job_level >= 75',
})
```

## Ranged attacks by target

`shootAt(target, duration)` takes a mob object, context symbol, or numeric
entity ID and fires without changing the cursor or battle target. It waits
for a matching completion or interruption, even when the start event was missed.
After either result it waits `duration` additional seconds. A matching
visibility rejection fails immediately. If neither start nor result arrives
within three seconds of dispatch, the shot times out. Once a start is observed,
the wait allows up to 15 seconds for the result.
If the target dies or disappears while the shot is pending, the wait ends
without the post-result delay.
Omit the duration for one second of padding or pass zero to skip the padding.
`shoot(duration)` continues to use the current target.
Both helpers stop movement and confirm facing before firing. After a Gambit
turn command, they give the heading two-thirds of a second to settle and allow
up to 1.5 seconds to confirm facing. When called
from a waypoint hook, the route stays active and continues after the hook.

`canShootAt(target)` checks your live ranged equipment, whether you're already
acting, and whether the target is alive, valid, and within 25 yalms.
`canRA()` checks ranged equipment only.

## Finding mobs

`findMob(identifier, distance, withAggro)` and
`findMobWhere(identifier, expression, distance, withAggro)` return the nearest
eligible mob. Pass `nil` for the identifier to search across all names. Omit
`withAggro` or pass `nil` to accept either state, pass `false` for non-engaged
mobs, or pass `true` for engaged mobs.

A failed mob search clears the context's `mob` value. On success, `findMob`,
`findMobWhere`, and `findFirstMob` set `mob`. `findNextMob` sets
`find_result`, which it also clears on a miss. `findMobs` returns its matches
as a list and leaves the current selection alone when it finds matches.

`findMob(identifier, options)` and `findMobWhere(identifier, expression, options)`
also accept `min_distance`, `max_distance`, `bearing`, and `with_aggro` in an
options table. Distance bounds are inclusive. With only a maximum, the minimum
is zero. With only a minimum, there is no upper bound. If both are omitted,
the default maximum is 50 yalms. `findMobs`, `findFirstMob`, and `findNextMob`
accept a distance-bounds table as their first argument.

All supplied filters must match. A bearing uses degrees
relative to the player's current heading, with 0 straight ahead and 180 behind.
Ranges include both endpoints. `"340-20"` wraps across 0, and `"180+/-75"`
covers 75 degrees to either side of straight behind.

```lua
findMob(nil, {min_distance = 15, max_distance = 20, bearing = "340-20", with_aggro = false})
findMobWhere(nil, "hpp < 100", {bearing = "180+/-75"})
findMobs({min_distance = 15, max_distance = 20}, "Lentic Toad")
```

`bearingInRange(target, range [, looker])` is also available in predicates.
It uses the player's live heading by default. Supply a looker with position
and heading to check the bearing from another reference.

### Finding enemies attacking party members

`findMemberTargetedBy(enemy [, targets])` accepts an enemy object such as
`bt` or its numeric ID. It returns the member that enemy was last observed
attacking and sets `member`. A miss clears `member`.

`findMobTargeting([targets [, options]])` returns the nearest living,
locally targetable, claimable enemy last observed attacking a matching member.
The member is the second return value. The call sets `mob` and `member`
together and clears both on a miss. Finder options match `findMob`, with a
default maximum distance of 50 yalms.

For both calls, pass a member object, a member ID, or regular target selectors
such as a character name, `'mages'`, or `{'healers', '~me'}`. Omit `targets`
to accept any roster member. For example, use `findMobTargeting('mages',
{max_distance = 15})` in a `when` clause and use `mob` as the target of Provoke.

These calls use the last observed direct melee or ranged attack, including
misses. The observation has no fixed timeout. A newer direct attack updates
the target. An attack on someone outside the roster, a known death, an
unclaimed disengage, or a non-shareable claim clears the observation. It
also clears when the target leaves the roster or you change zones. Gambit
collects and shares observations even when enhanced aggro filtering is
off or paused.

## Luopan tracking

Gambit records Blaze of Glory and Widened Compass when a Geo spell starts
and applies that snapshot to the Luopan on successful completion. Manual
casts and abilities use the same event tracking as automated ones. Ecliptic
Attrition, Lasting Emanation and Dematerialize are recorded on successful use.
Dematerialize uses the ability resource duration (normally 60 seconds).
Life Cycle restores HP and does not change the dismissal delay.

| Context function | Result |
| --- | --- |
| `luopanRadius()` | Configured horizontal radius in yalms, or `nil` without a pet |
| `luopanEnhanced()` | Whether the current Luopan has any tracked enhancement |
| `luopanHasEnhancement('Blaze of Glory')` | Whether the named enhancement is tracked on this Luopan |
| `luopanOutOfRange(bt)` | Whether the target has stayed beyond the radius for the configured delay |
| `luopanOutOfRange(bt, 5)` | Same check with a five-second override |

The timer starts on the first out-of-range check. Returning to the radius,
losing position data, changing the battle target or replacing the Luopan
resets it. The battle profile begins checking after five seconds in battle
and requires the configured Geo spell and Full Circle to be ready. The base
GEO actions handle replacement when the cast target is in range.

Configure `vars.geomancy.luopan` in a GEO profile. The defaults use
`radius` 6 and `widened_radius` 12. The widened radius stays with the
summoned Luopan. Activating Widened Compass later leaves its radius unchanged.

| Enhancement | Delay setting | Default seconds |
| --- | --- | ---: |
| Blaze of Glory with Ecliptic Attrition | `combined_dismiss_delay` | 20 |
| Blaze of Glory, Widened Compass or Dematerialize | `enhanced_dismiss_delay` | 15 |
| Ecliptic Attrition | `attrition_dismiss_delay` | 10 |
| Lasting Emanation | `lasting_dismiss_delay` | 5 |
| None | `dismiss_delay` | 3 |

The first matching row applies. Automatic `use_widened_compass` and
`use_blaze_of_glory` default to false. Enable either in the encounter profile
where you want to spend it. Both require a ready Geo spell and a valid
in-range recipient. `use_dematerialize`, `use_ecliptic_attrition` and
`use_lasting_emanation` default to true. Tracking starts fresh after an
addon reload, zone or job change, or logout. An existing Luopan's earlier
enhancements cannot be reconstructed from a reload.

## Relative positioning and following

`distanceBetween(a, b)` returns the straight-line horizontal distance in yalms
between two mobs, context symbols, or tables with numeric `x` and `y` fields.
You can mix these inputs. It ignores elevation and model size and returns
`nil` if either position is missing or invalid.

```lua
distanceBetween(bt, mob)
distanceBetween(bt, {x=500, y=500})
```

`alignRelative(target, partner, angle, distance)` positions you around `target`
relative to the ray from target to partner, independent of either heading.
`0` is the partner's side, `180` is opposite, and positive angles follow `align`'s
convention. Distance defaults to 5 yalms from the target's center, without mob-size
adjustment. Targets and partners may be context symbols, raw mobs, or `{x,y,z}`
positions. Mob positions are refreshed; missing/invalid or coincident reference
positions return false. Success means arrival within normal movement tolerance;
each call allows up to three seconds of movement and respects movement reservations
and immobilizing effects.

Both `alignRelative` and `follow_leader.align_relative.angle` accept the usual
alignment names (`aft`, `backside`, `lefter`, `side`, etc.) and angular ranges
such as `180+/-30`. Here the reference is the target-to-partner ray, not the
target's heading. `aft` allows 180 +/- 15 degrees; `backside` allows 180 +/- 30.
Within an allowed arc, followers retain their current bearing and only correct
their distance as needed. Valid in-flight follow destinations are retained.
Numeric angles remain exact. Arcs do not assign separate party-member positions.

```lua
findByName('???') and alignRelative(find_result, party_leader, 180)
```

The stock `follow-leader` import supports an optional mode:

```json
{
  "vars": {
    "follow_leader": {
      "align_relative": {
        "target": "???",
        "target_expression": "any(zone_search, 'EschaZiTah') and findByName('???')",
        "activate_distance": 5,
        "release_distance": 7,
        "angle": 180,
        "distance": 5
      }
    }
  }
}
```

`target` accepts a name or mob/position object. When supplied, `target_expression`
is evaluated instead; false/nil does not fall back to `target`.
Activation uses leader-to-target horizontal distance, not the alt's distance.
The defaults are activation 5, release activation + 2, angle 180, and distance 5.
Release distance must be at least activation distance. Set `disabled: true` inside
`align_relative` to disable the mode. Existing follow eligibility and engagement
suppression settings still apply.

While active, following yields to positioning and stays suspended after arrival.
An unchanged route continues without restarting on each check. If the target
disappears, the expression stops matching, or the leader leaves the release
radius, normal following resumes. `followLeader(partner, config)` performs this
mode selection; omitted arguments use `party_leader` and `vars.follow_leader`.
Set `align_relative.hold_on_target_loss: true` to retain an already active
target's last position when it disappears or its expression stops matching.
This option defaults to false. Holding ends when the leader leaves the release
radius, the zone or follow partner changes, or relative alignment is disabled.
It bridges spawn-trigger disappearance before a battle target becomes available.
With a configured alternate follow target, that partner is the reference leader.

## Continuous waypoint routes

`waypointRoute(config)` starts or refreshes one smart-move job for an entire
point sequence. Omit `config` to use `vars.waypoints_ex._current`, falling back
to the route selected by `vars.waypoints_ex.active`. Repeated calls with the
same object refresh the job without restarting it.

```json
{
  "mode": "bounce",
  "delay": 3,
  "corner_radius": 1.5,
  "tolerance": 0.5,
  "turn_pause": 0.35,
  "points": [
    { "x": 10, "y": 20 },
    { "x": 20, "y": 30, "corner_radius": 2 },
    { "x": 30, "y": 20, "corner_radius": 0, "pause": 0.5 }
  ]
}
```

For routes run by `waypoints-ex`, `delay` sets the minimum `state_time` in
seconds before the import requests movement (default zero). With `"delay": 3`,
other idle actions such as ring use can run during the first three seconds
after battle. Idle and pull share a timer. The delay also applies on initial
entry into that mode and does not restart at each point. Direct calls to
`waypointRoute` bypass this import condition.

For a timed route with camp at the first point, set `departure_precondition`
on the route to an array of action expressions. The `waypoints-ex` import
calls `waypointDepartureReady()` before requesting movement. Conditions
apply at initial startup on the first point and while departure from
that stop is pending. A false result preserves the pending departure,
lets other idle actions run and delays the departure hook. The import
rechecks on subsequent passes. Returning to camp remains possible.
Use a timed first point without `passthrough` so the action loop gets a
chance to check between legs. Direct calls to `waypointRoute` bypass
the import checks.

The idle scheduler defers an action for ten seconds after its third
consecutive incomplete attempt in the same idle period. Further failures
renew the delay. A completed action or a gap of more than 30 seconds
between failures clears the count. Battle actions retain their usual retry
timing.

Gambit records the first deferral and its last observed result in
`.data/action-errors/<player>/`. It also logs a stationary waypoint runner
when idle checks continue without a target for 30 seconds beyond the route
delay and the runner stays within one yalm. Reports repeat at most once
per minute during the same stall. They include the last action, coordinates,
route progress, pending departure and movement availability.

The route begins at the nearest point, or advances immediately to the following
point when already within the nearest point's arrival tolerance. `mode` defaults
to `bounce`; `cycle` wraps from the final point to the first. Intermediate points change the active
destination without ending movement. Bounce endpoints stop, turn around, wait
for `turn_pause` (default 0.35 seconds), and then explicitly resume toward the
next point.

`corner_radius` controls how close the character gets before selecting the next
point. It defaults to zero, which uses `tolerance` or smart-move's normal
tolerance and preserves precise waypoint travel. Larger radii cut the corner
and produce smoother paths. Each point can override `corner_radius` and
`tolerance`; `pause` forces a stop before continuing. Set `duration` in seconds
on the route to give every leg a time limit. A point's `duration` overrides the
default for travel toward that point, and zero opts out. A positive duration
holds Gambit's action and engagement loop until arrival, timeout, or
cancellation. On arrival the movement job stops at the waypoint, and the
action loop can run before it requests the next leg. Legs without a positive
duration run in the background. Set `"passthrough": true` on a timed point to
continue into the next leg without an action break. Each timed leg gets its own
timeout. If the next leg is untimed, movement continues in the background and
the action loop resumes. An optional
route-level `heartbeat` controls how long the route may advance without its
action being refreshed; when configured, an expired route finishes its current
segment and waits at that waypoint until refreshing returns. Set `jitter: false`
to disable obstacle escape behavior for that route. Automatic rescheduling after an interrupted action is refused while
engaged by default, preventing a pre-battle route from reclaiming movement from
engagement behavior. Set `allow_engaged: true` on a route to permit that automatic
reschedule; ordinary calls to `waypointRoute` remain governed by their action's
own conditions.

Set `"verbose": true` on the route to log each arrival in cornsilk using the
waypoint's configured coordinates.

Set `"disabled": true` on a point to skip it and its hooks while keeping it
in the configuration. If all points are disabled, the route stops.

A point can also have a `when` expression or an array of expressions.
Arrays run in order and stop at the first false result, just like action
conditions. Gambit checks the condition when choosing a point and while
approaching it. A skipped point's hooks do not run. `disabled: true`
takes precedence over `when`.

```json
{ "x": 148, "y": 537, "passthrough": true, "when": ["is_night", "not bt"] }
```

Set `hook_timeout` on a route to limit each arrival or departure hook in
seconds. The frog route uses 15. Omitting the setting or using zero keeps
the existing unlimited behavior. The timer covers the full command list
and takes effect at coroutine yields, so it can interrupt `wait()` but
cannot interrupt Lua code that never yields. On timeout Gambit logs the
hook, skips its remaining commands and stops that leg. The next route
request uses the saved progress. Commands already sent remain in effect.

Individual points accept `onenter` and `onleave` in the same string or array
format as action `commands`. A hook can also be an object with
`command_lua`, `commands`, or both. The Lua block runs first and shares the
waypoint context across its lines and any waits. `onenter` runs when navigation reaches the point,
including at a passthrough point. At a regular point, navigation stops and
faces the next point before `onleave`. At a `passthrough` point, navigation
starts moving toward the next point before `onleave` and keeps moving unless
the hook stops it. Explicit pauses and reversals still pause the route before
departure. The movement worker checks the next arrival after the hook returns,
so a long-running passthrough hook can overshoot a nearby point. At a timed
stop, the hooks can run on opposite
sides of a battle. Starting already at a waypoint runs its departure hook
without an arrival hook. A cancelled or timed-out inbound leg does not count
as arrival. Hooks run in the movement worker, so use them for commands such
as changing strategy and avoid starting a move that waits on that same worker.

Use `waypoint.vars` in waypoint `when`, `onenter`, and `onleave` code.
Each evaluation starts with a copy of `vars.waypoints_ex.vars`, then applies
the route's `vars` and the point's `with_vars` in that order. Each layer
replaces values by key. Inside the evaluation, both paths refer to the same
copy, including across waits. Outside a waypoint, use the full path to set
shared defaults, for example `setVar('waypoints_ex.vars.pull_mob', 'Devouring Mosquito')`.

```json
{
  "vars": {
    "pull_mob": "Devouring Mosquito",
    "pull_simple": "findMob(waypoint.vars.pull_mob or nil, 16, false) and canUseAbility('Provoke') and useAbility(mob)"
  },
  "points": [
    {
      "x": 148,
      "y": 537,
      "with_vars": { "pull_mob": false },
      "onleave": "execute(waypoint.vars.pull_simple)"
    }
  ]
}
```

The east-hill route's pull helpers treat an omitted or false `pull_mob` as an
unrestricted name filter.

```json
{
  "x": 148,
  "y": 537,
  "onenter": ["sendCommand('send @others gbt config -strat nearest')"],
  "onleave": ["sendCommand('send @others gbt config -strat leader')"]
}
```

Both route types retain their current waypoint and travel direction through
pauses such as casting a cure or using an item. After a pause, the route uses
arrival tolerance for the saved waypoint and then resumes normal cornering.
A scoped route reassesses the
nearest waypoint when the action's battle scope changes. An unscoped route keeps
its destination and direction across those changes. In
`waypoints-ex`, `scoped` also selects a battle-scoped action for requesting the
route. Saved progress is discarded on settings reload, zone change, shutdown,
or when the route's points or traversal mode change.

Set `vars.waypoints_ex.runner` to a target selector such as `"leader"` or a
selector array such as `["war", "ranged"]` to restrict who runs routes by default.
Set `runner` alongside `points` on a route to override that default. For example,
`waypoints_ex.data.despot_farm.runner` can be `["war", "pld"]` even when the
shared selector is `"leader"`. An empty array matches nobody. An omitted or
null route selector inherits the shared selector.

When neither level specifies a `runner`, a Boolean `leader_only` on the active route
overrides `waypoints_ex.leader_only`. For example, setting
`waypoints_ex.data.despot_farm.leader_only` to `false` lets everyone run
that route even when the shared setting is `true`. A missing, null, or
non-Boolean route value inherits the shared setting. Both movement and the
`runners` hook selector use this rule.

Inside `onenter` and `onleave` hooks, `runners` selects the party members
eligible to run that route. Gambit resolves the list when the hook starts.
Use `partyNames('runners')` to inspect it, `sendParty(command, 'runners')`
to send to it, or `sendParty(command, '~runners')` to send to the rest of
the party. Roster lookups can use `{'*', '~runners'}` for that complement.
`runners` is available only inside hooks and cannot define a route's runner
list. Each runner can execute the hook, so use a sender condition for commands
that should run once per party.

The reference character skips following and alignment when the resolved partner
is themselves, including when `follow_leader.target` explicitly names them.

## Equipment slot information

`itemInfo(item)` resolves static item resource metadata by name, ID, resource,
or inventory wrapper. It returns that resource and assigns it to `item_info`.
Missing items return `nil` and clear `item_info`. Unlike inventory selection
helpers, it does not change `item`, so it can safely be used before an equip or
item-use command. Fields depend on the resource; ammunition exposes
`ammo_type`, while ranged weapons expose `range_type`.

`slotInfo(slot)` inspects confirmed equipped gear in a named slot such as `main`,
`sub`, `range`, or `ammo`. It returns an object and assigns it to `slot_info`.
Empty or invalid slots return `nil` and clear `slot_info`. It does not change `item`.

`canUseWeaponSkill(...)` checks enemy distance without turning. Melee skills
use six yalms or the listed range if longer. Archery and Marksmanship use
20 yalms. These limits use Gambit's configured distance measurement.
`useWeaponSkill()` checks the live target before turning and again at
dispatch. It can turn in place and wait half a second, but never starts an
approach. Self-targeted skills skip enemy distance and facing checks.

`canUseWeaponSkill(...)` includes equipment readiness for ranged weapon skills.
Archery requires an equipped Bow with Arrows, while Marksmanship requires an
equipped Crossbow with Bolts or Gun with Bullets. A known ranged weapon skill is
not considered usable when its weapon or compatible ammunition is missing.

The object includes `slot`, `id`, `name`, `item` (the resource record), `skill`,
and boolean flags `one_handed`, `two_handed`, `shield`, `h2h`, `archery`,
`marksmanship`, and `throwing`. Flags describe the equipped item's category;
hand-to-hand and ranged equipment are not classified as one- or two-handed.
Unrelated armor has all flags false. Ranged ammunition follows its resource skill.

```lua
canUse('Hasso') and not hasEffect('Hasso') and slotInfo('main') and slot_info.two_handed
```

## Case-insensitive table keys

`caseInsensitiveKeys(table)` returns a new table with its immediate string keys
lowercased. Numeric keys and all values are preserved; nested keys, item names,
and expression strings are not altered. Ambiguous keys such as `Doom` and `doom`
raise an error. The input table is not modified.

```lua
setVar('my_named_sets', caseInsensitiveKeys(vars.my_named_sets))
```

This is an opt-in helper available to normal actions and event rules. Loading
actions can normalize configuration once per load. Later additions/replacements
must follow the same key convention or be normalized again. No variable paths
are automatically normalized by Gambit.

Event conditions should use `event.matches(nameOrId)` for case-insensitive
English-name comparisons or numeric/numeric-string ID comparisons; see
[matching events](events.md#match-event-names-and-ids).

## English resource-name aliases

`resourceAliasKeys(table)` returns a shallow copy with both spellings of known
English resource-name pairs available as keys. Values, numeric keys, and
unrelated names are preserved. It does not generally lowercase table keys.
Defining conflicting values under both aliases raises an error; applying the
helper repeatedly to its own output is safe. When replacing a definition after
expansion, build a fresh definition table or remove the old mirrored alias first,
so two aliases do not retain conflicting values.

```lua
setVar('my_spell_sets', resourceAliasKeys(vars.my_spell_sets))
```

Use this opt-in helper in loading actions for custom named gear tables. Keys
added/replaced later should be expanded again. Gambit does not inspect variable
paths automatically. `event.matches(...)` independently accepts either spelling
for spell, ability, weapon-skill, pet-ability, and enemy-action events.

| Monster ability name | Blue Magic spell name |
|---|---|
| Atramentous Libations | Atra. Libations |
| Everyone's Grudge | Evryone. Grudge |
| Nature's Meditation | Nat. Meditation |
| Orcish Counterstance | O. Counterstance |
| Quadratic Continuum | Quad. Continuum |
| Tempestuous Upheaval | Tem. Upheaval |
| Winds of Promyvion | Winds of Promy. |

The explicit pairs live in `meta/resource-name-aliases.lua`. Both lookup
directions are prepared once; internal spell and monster-ability lookups retain
the resource-name cache. Resource IDs and original displayed names are unchanged.
Aliases do not merge same-named resources or make IDs interchangeable between
resource tables. Buff, status, and zone matching do not use these action aliases.

## Action variable bridge

`getActionVar(name)`, `setActionVar(name, value)`, and
`resetActionVar(name)` explicitly access the persistent action-variable
state used by ordinary actions and panel expressions. They follow the same dot
path and optional leading `vars` conventions as `getVar`, `setVar`, and
`resetVar`.

Ordinary action contexts already operate on action state, so these helpers
are mainly useful in event handlers. Event variables are isolated per request;
`setVar` and `setVarGlobal` intentionally modify only that event request.
`setActionVar` publishes an observed event value for later actions or panel
rows without weakening event-variable isolation.

```lua
setActionVar('omen.objective.type', 'weapon_skill')
setActionVar('omen.objective.active', true)
```

## Session variables

`session` is an in-memory variable tree for observed state that should survive
action reloads, event reloads, and namespace changes. It lasts until Gambit is
unloaded or reloaded and is never written to disk. Use `getSessionVar(name)`,
`setSessionVar(name, value)`, and `resetSessionVar(name)` to access it. Resetting
a parent path clears that complete branch:

```lua
setSessionVar('nyzul.current_floor', 4)
resetSessionVar('nyzul')
```

Expressions may read the tree directly, for example
`session.nyzul.current_floor`. Unlike action variables, session variables have
no configuration defaults or original values to restore. They should therefore
be explicitly cleared at the end of the lifecycle that owns them, such as a
zone-leave event.

## Panel checklist state

`checklistSet(checklistId, itemId, checked)` saves a boolean at
`vars.panel.<checklistId>.<itemId>` and returns it. Nil and false become false;
all other Lua values, including zero and empty strings, become true.
`checklistGet(checklistId, itemId)` returns a boolean; missing state returns false.

Both helpers use shared automation variables, including from event handlers and
scoped actions. They work while the checklist is hidden. State is not saved to
panel preferences. IDs follow the [panel checklist rules](status-panel.md#objective-checklists).

```lua
checklistSet('sortie_a', 'kill_5_abject', true)
checklistGet('sortie_a', 'kill_5_abject') -- true
```

## Coordinating party coverage

Run the same function on each eligible provider. For example, `invis_all`
selects one assigned player missing Invisible on each pass.

```json
{
  "name": "invis_all",
  "when": ["not bt", "canPartyCover({spell='Invisible', max_distance=15, self_last=true})"],
  "commands": ["wait(usePartyCover() and 3 or 1)"]
}
```

`canPartyCover` reads the effect and job levels from the spell resource.
`sneak_all` uses the same rule with `spell='Sneak'`. Both use only the
specified spell. For a party-targeted job ability, use `ability` instead of
`spell`. Supply `providers` when job levels are missing and `effect` (buff ID
or name) when the resource lacks the recipient's status. Use actions that
apply a trackable buff to the target. Pet commands are unsupported.

Selection sets `member`, `members`, and `member_count`. `usePartyCover()`
attempts the selected action once, rechecking the party slot, range, living
status, and buff just before sending. The example waits three seconds on
success and one second on failure.

For custom commands, `canPartyCover(expression, options)` selects members
without preparing an action.

```lua
canPartyCover('not hasBuff("Sneak")', {
    providers = {WHM=20, RDM=20, SCH=20},
    max_distance = 15,
    self_last = true
})
```

`providers` maps job abbreviations to minimum levels. Either main job or
subjob can qualify. Providers cover themselves if the action allows self
targeting. Other players, including those without known job data, enter the
recipient list. Dead or invalid members and other alliance parties are excluded.

For party-targeted spells and abilities, Gambit includes Trusts as recipients
only when the resource also allows NPC targets. Protect and Shell qualify.
Sneak and Invisible skip Trusts. Trusts never act as providers. Set
`include_trusts=false` to limit coverage to players. The expression form has
no resource to check, so it excludes Trusts unless given `include_trusts=true`.

If the buff is still missing after two attempts within 30 seconds, the caster
reports the name and temporarily gives up that recipient. Windower IPC tells
other Gambit clients in the party and zone to let the next in-range provider
take over. The original caster can retry after `retry_delay` seconds (default
5, configurable up to 60). Providers remain responsible for their own buffs.
Seeing the buff clears the count. Pre-cast cancellations and interruptions
don't count.

Repeated functions using the action form of `canPartyCover` keep checking
the party after finishing their own list. If the number of missing buffs
doesn't decrease for `coverage_timeout` seconds (default 20), the function
reports unconfirmed names even in silent mode and skips its `on_exit`
command. This check runs between iterations. It does not stop manual movement
or unrelated commands. For a shorter retry and timeout, use
`canPartyCover({spell='Sneak', max_distance=15, self_last=true, retry_delay=3, coverage_timeout=12})`.

Both lists are alphabetical. Providers take turns covering recipients, with
the next provider taking over if the first is outside the optional
`max_distance` in yalms. The expression runs after assignment, so seeing a
buff arrive does not shift the remaining assignments. `self_last` puts the
provider's own turn last.

Clients calculate assignments locally. They need consistent party and job
data, and positions when using a range limit. Job levels cannot establish
who learned a spell or who ran the function. An inactive provider can leave
their share uncovered.

## Optional selector ordering

Expression selectors `partyAny`, `partyAll`, `allyAny`, and `allyAll` also accept
a final options table with `randomize`, `self_first`, and `self_last`. Only the last argument
is treated as options when it is a table; earlier arguments remain expression
formatting arguments:

```lua
partyAny('distance < %d', 15, {randomize=true})
partyAll('is_player', {randomize=true, self_first=true})
```

Options change ordering, not eligibility. Fresh enumerations shuffle once;
`partyAll`/`allyAll` retain that order while continuing an existing cycle.
Count helpers do not need ordering options. `partyAnchorByName` retains its
deterministic preference ordering.

`self_last=true` moves yourself to the end after shuffling, if you match the
selection. Other members retain their relative order. If both `self_first` and
`self_last` are truthy, `self_first` wins. All three options default to false and
work with both expression and name-based selectors.

```lua
partyAny('is_player and not hasBuff("Sneak")', {randomize=true, self_last=true})
```

`partyByName(targets, options)` and `alliesByName(targets, options)` accept a trailing options table: `{randomize = true, self_first = true}`. Targets may be an array or separate arguments. Both options default to false. Randomization shuffles the resolved matches once per fresh enumeration, after exclusions and deduplication; self-first then moves yourself to the front if included. Neither option changes membership. Continuing the cycle preserves its order. These options are not used by `partyAnchorByName`, which keeps deterministic preference ordering.

`partyNames(targets)` returns a new array of matching party names in deterministic
selector order (alphabetical within each job/group, deduplicated with exclusions
applied). `partyMatches(targets, member)` tests membership; `member` defaults to
`me`. Both accept the existing names, jobs, groups, `me`, `*`, `^`, and `~`
selector syntax and leave `member`, enumerators, and target selection unchanged.
Both calls store the ordered member objects in `party_matches` and the first
one in `party_match`. `partyMatches` populates those fields even if the member
being tested is outside the selection. With no matches, `party_matches` is
empty and `party_match` is `nil`. The results belong to the current action.
Use `partyNames({'PLD', 'RUN'})[1]` for a consistent primary tank, or
`partyMatches({'melee_dps', 'ranged'})` to test whether the current character is a DD.
The `party` and `alliance` selectors also work in roster searches. They filter
the search's roster, so `alliesByName({'alliance', '~party'})` finds members of
the other alliance parties, while `partyNames('alliance')` stays within your party.
`zone` is available in the send family.
`selfMatches` checks yourself with the same selectors, accepting either an array
(`selfMatches({'melee', 'ranged'})`) or separate strings
(`selfMatches('melee', 'ranged')`). Exclusions work in either form, such as
`selfMatches('mages', '~WHM')`. Use one array or separate selector strings;
mixing an array with additional arguments is not supported. Empty input matches nobody.
Role resolution depends on known party job information; no match yields an empty
array or false. Client-relative selectors such as `me` and `^` should not be used
for a shared cross-client WS order.

Party-roster selectors accept a one-based index on jobs, groups, and `leader`.
Indexed selectors rank the party leader first when they match the base
selector, then rank the other matches alphabetically by character name.
`war.1` selects a WAR leader or the first WAR alphabetically. `war.2` selects
the second WAR in that order and matches nobody if there is only one WAR.
`healer.1` can also be used as a waypoint `runner`. The `^` prefix removes
yourself before indexing. Exclusions such as `~war.1` remove the indexed character from
the combined results. Optional result ordering applies after indexed selection.
The send functions accept the same indexes and resolve them against the sender's
party roster before applying recipient filters. For example,
`sendZone('gbt show', 'war.2')` targets the second WAR in the sender's party
if that player is in the zone, and `~war.1` excludes the first WAR.

`findPrimaryTank()` returns the participant selected by the same deterministic
policy used by `isPrimaryTank()`, or `nil` when no eligible tank is present. It
also assigns the result to `primary_tank` for reuse later in the action. The
party leader wins when eligible; otherwise the order is PLD, RUN, NIN, WAR, then
other eligible jobs, with names breaking ties alphabetically. PLD and RUN are
eligible without Provoke; other player jobs require access to Provoke, while
Trust eligibility comes from Trust tank metadata.

`setPrimaryTank(member)` overrides that automatic choice using a party-member
object, mob wrapper, player name, or server ID. Passing `nil` or `false` clears
the override. Only stable identity is retained: every `findPrimaryTank()` call
resolves a fresh member from the current party and uses the override only while
that member has `is_participant == true`. If the member is absent or outside the
local participant group, selection falls back to the normal deterministic
policy. The override does not require the selected member to otherwise qualify
as an automatic tank candidate.

### Primary healer and Scholar Arts

| Helper | Returns true for |
|---|---|
| `isHealer(member)` | WHM, RDM, or SCH with Light Arts or Addendum: White |
| `isNuker(member)` | BLM, RDM, BLU, GEO, or SCH with Dark Arts or Addendum: Black |
| `isBackupHealer(member)` | A participating healer with another member selected as primary |

Omit `member` to check yourself. RDM qualifies for both roles. A SCH with
neither observed stance qualifies for neither. Job selectors such as
`selfMatches('healers')` continue to use static job membership.

`findPrimaryHealer()` returns the selected party participant and sets
`primary_healer`. Both are nil if no one qualifies. `isPrimaryHealer()`
refreshes that selection and returns whether you were chosen.

1. WHM
2. SCH with observed Light Arts or Addendum: White
3. RDM

Only the highest eligible tier competes. Within it, the party leader wins,
then alphabetical name (case insensitive), then lowest server ID. Selection
uses the local client's participating members, known main jobs and buff data.
Clients with different information or ranges can reach different results.

`hasLightArts(member)` and `hasDarkArts(member)` recognize the corresponding
Addendum. Omit the argument to check yourself. Both return false without a
matching observed effect. Missing buff data therefore cannot establish that
an SCH has neither stance.

`setPrimaryHealer(member)` accepts the same identities as `setPrimaryTank`.
The local override takes precedence over job and Arts while the member
participates. Automatic selection resumes while they are unavailable.
Clear it with `setPrimaryHealer(nil)` or `setPrimaryHealer(false)`.
Use `primary_healer` in target lists, `^primary_healer` to omit yourself,
or `~primary_healer` to exclude the selected member from a group.

## Member positioning

### Movement reservations

Cooperating actions can declare `"movement_owner": "corsair-rolls"` (or another unique owner name) and call `reserveMovement(seconds)` before starting a movement sequence. It returns false if another owner holds the reservation. Repeated acquisition by the same owner does not extend the deadline.

`hasMovementReservation()` checks whether the current action owns the reservation; `releaseMovement()` releases only its own reservation. `movementAvailable()` is true when no reservation exists or the current action owns it. Use it as a precondition in ordinary movement actions to skip without consuming a scheduler hit.

`resumeMovement(seconds)` keeps an existing reservation or acquires one for continuation in a new section/encounter context. It refuses to restart a reservation that expired or was released in the same context. A genuinely new operation uses `reserveMovement(seconds)`. Roll Double-Up actions use continuation only after checking ability availability and the roll policy, allowing an unfinished roll to continue across battles without repeatedly renewing a timed-out reservation.

Reservations cancel existing addon movement when acquired, and cancel movement when released or invalidated. They expire on the next reservation check after the deadline, and are invalidated by action-section, encounter-scope, zone, or variable-state reload changes. `align`, `align2`, `move`, `follow`, and `cancelFollow` reject competing callers with `nil, 'reserved'`. Facing and non-movement actions remain available. Direct movement commands outside these context helpers bypass this mechanism.

Optional roll alignment uses this reservation through its initial roll and Double-Up actions. Frontline engagement, member engagement, and idle follow-leader check availability before running. The configured roll alignment timeout bounds the entire reservation, including the initial approach.

Import `member-engagement` into the section where you want to stay near a party member. Configure it with:

```json
"member_engagement": {
  "targets": ["^WHM"],
  "distance": 2,
  "duration": 3,
  "max_distance": 30,
  "tolerance": 1
}
```

These are the default distances and duration; targets default to an empty array, which disables movement. Normal party selectors, including jobs, roles and exclusions, are supported. The action moves when farther than `distance + tolerance` yalms, aiming for `distance`; being closer is acceptable. Its action frequency remains three seconds. `duration` defaults to three seconds per alignment attempt; `retry_delay` defaults to ten seconds of postponement after movement failure. Avoid importing competing positioning actions in the same section.

`partyAnchorByName(targets, maxDistance, excludeSelf)` selects a living, valid party member within `maxDistance` yalms (default 30). Yourself is eligible when matched by the selectors unless `excludeSelf` is true; `member-engagement` explicitly passes true. Self-exclusion happens before selection so another eligible member can be chosen. It returns and sets `member`, or returns nil and clears `member` if nobody qualifies. Selection is reevaluated in deterministic selector order using fresh party data each time; a preferred member becoming eligible again takes precedence. It does not advance the normal member enumerator. Nil or empty targets select nobody. The helper supplies stable positioning targets; it does not engage or change the battle target.

## Ability Functions

These functions are related to the use of job abilities.

- `canUseAbility(name1, name2, ... , nameN)` - Results in the first usable ability from the list of provided abilities that is ready to be used, or nil if none are usable. Typically used in the `when` condition to determine if an ability can be used. The match will be saved to the context symbol `ability`, and subsequent calls to `useAbility` without an ability name will use this instead.
  - Will not trigger if you are asleep or suffering from amnesia.
  - Abilities that use TP (such as DNC waltzes or sambas) will only trigger if the required TP is available.
  - <!-- Need to investigate job abilities that use finishing moves, pet commands, others? -->
- `useAbility(target, ability)` - Use an ability on the specified target. If no target is specified, the current battle target will be used instead. If no ability is specified, the result of the most recent `canUseAbility` will be used.



## Item Functions

`findKeyItem(nameOrId)` returns the key-item resource only if you currently own it, otherwise nil. It also sets `key_item` on success and clears it on failure. For example, `findKeyItem('chipped sandworm tooth')` or `findKeyItem(1477)` checks the same Abyssea key item. Name lookup uses the shared resource cache; ownership is read live on each call, including after acquiring or consuming a key item. This context helper differs from the internal resource-only lookup of the same name.

These functions are related to the use of items.

- `canUseItem(name1, name2, ... , nameN)` - Results in the first usable item from the list of provided items that is ready to be used, or nil if none are usable. Typically used in the `when` condition to determine if an item can be used. The match will be saved to the context symbol `item`, and subsequent calls to `useItem` without an item name will use this instead. 
  - Can be used with enchanted equipment, though it **does not** take item activation timers into account (i.e. the five second countdown after equipping a Capacity Ring). It **does** take into account reuse timers  (i.e. the two hour cooldown after using a Capacity Ring).
  - Can be used with food, and it will not trigger if you're already fed.
  - Will not trigger if you are asleep.
- `useAbility(target, ability)` - Use an ability on the specified target. If no target is specified, the current battle target will be used instead. If no ability is specified, the result of the most recent `canUseAbility` will be used.



## Spell Functions

- `canUseSpell(name1, name2, ... , nameN)` - Results in the first usable spell from the list of provided spells that is ready to be used, or nil if none are usable. Typically used in the `when` condition to determine if a spell can be used. The match will be saved to the context symbol `spell`, and subsequent calls to `useSpell` without a spell name will use this instead.

See [Spell families](spell-families.md) for `best:` and `ready:` selection
and `expandSpellFamilies(spells)` examples.
  - Will not trigger if you are asleep or silenced.
  - Will not trigger if you have insufficient MP.
  - Will not trigger if the spell is not applied (BLU magic)
- `useSpell(target, spell)` - Use a spell on the specified target. If no target is specified, the current battle target will be used instead. If no spell is specified, the result of the most recent `canUseSpell` will be used.



## **Combined: Abilities, Items, and Spells**

Sometimes, you may find yourself wanting to use the best option spanning spells, abilities, and items rather than limiting yourself to just one type. 

For example, let's say you want to pick the best healing option between the various Curing Waltz abilities and Cure spells. You can actually ask Gambit to figure that all out for you by omitting the category entirely from the *canUse* and *use* functions.

- `canUse(name1, name2, ... , nameN)` - Similar to `canUseAbility`, `canUseItem`, and `canUseSpell`, but not limited to just one type. Finds the first usable entry from the list, and applies that to the context.
- `use(target, name)` - Use an ability, item, or spell on the specified target. If no target is specified, the current battle target will be used instead. If no ability is specified, the result of the most recent `canUse` will be used instead.

Here's an example:

```json
{
    "when": "me.hpp < 50 and canUse('Curing Waltz IV', 'Cure IV', 'Curing Waltz III')",
    "commands": "use(me)"
}
```

In plain English, this says:

> When my HP is below 50%, use the best available of Curing Waltz IV, Cure IV, or Curing Waltz III



## Buffs, Debuffs, and Effects

Action targets expose `buffs` as an array of known status IDs. Use the same
checks for yourself, a party member, a Trust, a pet or another visible mob.
For example, `hasEffect(member, 'Minuet') and effect_count >= 2` checks for
two Minuets. An empty array means Gambit knows of no effects on that target.

Gambit uses live player buffs for self and party snapshots when available.
An empty snapshot clears older observations. For other targets, the list
depends on observed packets, so an effect can be missing if its application
was out of view. Trusts also use [individual song observations](bard.md#tracking-songs-and-tiers).
Raw mobs passed to effect checks without a `buffs` array use the same lookup.

For packet-tracked effects, a completed attack, spell or ability clears inferred
Sleep, Lullaby, Terror, Petrification and Stun on the actor. A spell with a known
status that reports no effect can temporarily suggest that status is present
for up to 60 seconds. A resisted Sleep or Lullaby clears the sleep assumption
so the action can retry.

On a no-effect result, individual cleansing spells clear their own candidates.
Erase uses a limited list of removable debuffs, and Dispel checks the source of
observed benefits. A failed Cursna attempt leaves Doom tracked. These inferences
do not override live player buffs or party snapshots.

- `hasEffect(effect1, effect2, ... , effectN)` - Determine which (if any) effects are currently applied to you. The match will be saved to the context as a variable named `effect`.
  - This is aliased as `hasBuff`, and the two can be used interchangeably. 
- `hasEffectOf(name1, name2, ... , nameN)` - Similar to `hasEffect`, but allows you to specify the spell or ability that *causes* the effect rather than the effect itself. For example, you can call this with `Dream Flower` and it will detect if you are asleep. If matched, the resulting effect will be stored to the `effect` variable.

`hasAllBuffs([target,] [strictness,] buffs)` returns true only when every requested
buff is known on the target (yourself by default). Supply an array or separate
arguments, using buff names, IDs, or resource objects. Targets and the optional
`'use-strict'` / `'not-strict'` flags work as with `hasBuff`. An empty array returns
true. This query leaves `effect` and `effect_count` unchanged.

```lua
hasAllBuffs(bt, vars.required_buffs)
hasAllBuffs(bt, 'Protect', 'Shell')
hasAllBuffs({'Haste', 'Protect'})
```

Here's an example:

```json
{
    "when": "hasEffectOf('Silence') and canUse('Healing Waltz', 'Echo Drops')",
    "commands": "use(me)"
}
```

In plain English, this says:

> If I'm silenced, remove it with Healing Waltz (first choice) or some Echo Drops.
# Flexible alignment

`align(target, angle, distance, duration, noFace, tolerance)` supports exact angles and flexible positioning. Optional positional tolerance is in yalms; `aligned` and `aligning` accept it as their fourth argument. Frontline engagement uses `vars.frontline_engagement.tolerance`, defaulting to 0.5, for its alignment check and movement completion. Other callers retain their existing defaults. The same angle values work with `vars.frontline_engagement.angle`.

### AoE coverage

Use `cover_front` for a rectangle or cone extending from the player toward the
battle target. Use `cover_radial` for a circle centered on the player. Distances
are in yalms. The following example shows the stock defaults
when you select frontal coverage.

```json
{
  "vars": {
    "frontline_engagement": {
      "angle": "cover_front",
      "angle_period": 2,
      "coverage": {
        "range": 10,
        "width": 3,
        "min_mobs": 2,
        "min_gain": 1,
        "refresh_period": 3,
        "aggro_only": true,
        "avoid_sleeping": true,
        "fallback": "aside"
      }
    }
  }
}
```

The search scores the current bearing and 10-degree steps around the target
at the usual model-adjusted melee distance. It counts mob centers, including
the battle target. Frontal coverage defaults to a rectangle with full width
`width`. For a cone, set `coverage.shape` to `"cone"`. The nested
`coverage.angle` is the full opening in degrees (default 45, maximum 180).
For example, the cleave DRG setup models Sonic Thrust with 22.5° on either
side of the line to the target. Both cones and circles use `range` as the
maximum distance from the player and ignore `width`. Radial coverage ignores
`shape` and `angle`.

By default, positions hitting sleeping adds, enemies without evidence of
party aggro, or enemies with an outside claim are rejected. Set `aggro_only`
to `false` to include unclaimed passive enemies, or `avoid_sleeping` to `false` to
include sleeping adds. These settings are estimates based on visible enemies
and tracked effects. They cannot guarantee that an AoE will avoid a new add.

If no eligible position reaches `min_mobs`, the ordinary `fallback` angle
applies. By default a tie favors staying put, then the shortest move.
For `cover_front`, set `coverage.min_angle_gain` to favor more centered
positions at equal hit counts. For example, `5` requires at least a 5°
reduction in the average angle of secondary targets from the attack
centerline before leaving an equally productive position. Equally centered
positions still favor the shortest move. Omit this setting to disable it.
Use `frontline_engagement.distance_offset` to adjust the planned melee
distance in yalms before model padding.

To search multiple distances, add `"distance": {"min": 0.5, "max": 3.5, "step": 0.5}`
inside `coverage`. These are base distances in yalms, before model padding.
The target's configured minimum still applies. Both endpoints are included,
and the planner limits the search to 32 intervals per refresh. All distances
share one mob snapshot. The planner can keep the current position between
steps if it already provides good coverage.

At equal hit counts, the planner compares the best bearing at each distance.
Within `min_angle_gain` of the best centering, it favors the shortest move,
then the closer distance. Following and alignment use the selected distance.
The ordinary melee distance including `distance_offset` applies when the range
is omitted or no position reaches `min_mobs`. Weapon skill readiness always
checks the player's actual position.

`min_gain` specifies the additional hits needed to leave a safe bearing.
Coverage takes precedence over `distribute`. The chosen direction stays
fixed when the enemy turns. A target switch refreshes the search immediately.
Other angles perform no coverage scans.

`refresh_period` controls how often the search runs, in seconds. The separate
`angle_period` timer controls when a correction starts. For weapon skill rules,
`frontlineCoverageReady(vars.frontline_engagement)` checks the current position
against the cached neighbors' live positions and effects. Newly arrived enemies
are discovered on the next scan.

Set `coverage.wait_for_coverage` to a number of seconds (for example, 1.5)
to let all-out melee defer a weapon skill when the planned position would
reach `min_mobs` and gain at least `min_gain` additional targets (minimum one).
During the wait, the single-target fallback is held and alignment can start
without waiting for `angle_period`. Each check scores both positions against
the same live neighbors. Equal coverage releases the wait immediately.
Refreshing the plan does not restart the timer. Switching targets resets it.
At expiry the usual safety and hit-count checks apply on the next evaluation.
Omit the setting or use zero to disable the wait.

`coverage.wait_for_minimum_coverage` overrides that timeout only when the
current position falls short of `min_mobs`. Cleave DRG sets it to `1` with
`wait_for_coverage` set to `0`. This holds Impulse Drive for up to one second
if the planned position can safely reach the minimum. Sonic Thrust can fire
as soon as two targets are covered, even if moving farther could reach more.
If the opportunity disappears, the fallback becomes available immediately.
Both timeouts count from the first deferral on the current target.

For a temporary trace, set `coverage.diagnostics` to
`{"player":"Ladrian","weapon_skill":"Sonic Thrust","limit":150}`.
Gambit appends one JSON line per matching attempt to
`.data/coverage/<player>-YYYYMMDD.jsonl` up to the limit per addon load.
Remove the object to disable tracing. A prediction counts the primary target
plus neighbors marked `inside`. Bearings run from target to player in radians.
The last successful validation samples those neighbors again without a zone
scan. It records client positions before dispatch, which can differ from
positions at impact. Check `dispatched` and `outcome` before counting results.
Add `"fallback_skill":"Impulse Drive"` to also log that skill and the last
coverage check for the same target in that scheduler pass. The two skills
share the limit. `checked=false` means no matching check was recorded.
Otherwise `prediction.reason` distinguishes a ready position, insufficient
hits, a protected mob, insufficient cached neighbors, or excessive range.
When a protected mob vetoes the position, scoring stops at that neighbor.

### Alignment timing and distance

Set `vars.frontline_engagement.angle_period` to the number of seconds the
character must remain outside the configured angle before repositioning.
Returning to the angle or completing an angular correction resets the timer,
even if the enemy turns again before the next check. The library default is
`2` seconds. Set it to `0` for immediate corrections. Distance corrections
and facing can continue while the angle timer runs. Unfinished moves can
retry without waiting another full period on the same target. Switching
targets clears the alignment action's retry delay and starts a fresh
`angle_period` if the new target needs an angular correction. The first
eligible check assesses the new position immediately.

`executeLua(source, ...)` accepts a Lua source string or an array of Lua
source lines. It runs them as one chunk with shared locals and returns the
chunk's results. Gambit caches joined source for each unchanged array and
reuses the compiled code while it remains in the execution cache.

Frontline engagement caches `max(0.125, (distance or 0.5) + (distance_offset or 0))`
and its effective radius multiplier using variable scope. Smart Move applies
`radius_multiplier` from the options object when resolving each target-relative destination; frontline defaults it to `0.25`. A numeric multiplier replaces the automatic player/target size adjustment with `max(0, target.model_size or 0) * max(0, radius_multiplier)`. For example, distance `0.5`, offset `0.25`, and target model size `4` produce a final center distance of `1.75` yalms. Zero means no size adjustment; missing or null retains legacy behavior (alignment adds half the combined player/target sizes, following adds three quarters, unless global `useRawDistances` is enabled). An explicit multiplier also applies when global raw distances are enabled.
When the configured frontline `distance + distance_offset` is greater than 12,
frontline internally uses an effective radius multiplier of zero. The configured
value is preserved; only the resulting long-range positioning is measured from
the target's center.

`align`, `aligned`, `aligning`, and `alignWithRetry` accept this through their existing options argument. `follow(target, distance, options)` now accepts the same optional object. `followDistance(target, distance, options)` returns the resolved center distance for follow range checks without starting movement. Frontline uses it with `center_distance` so range checks and following agree, and forwards the same options to alignment checks and movement. The rear-engagement import inherits this behavior. Smart Move retains its separate mounted-follow and lateral-follow offsets. Follow resumption preserves the original requested distance and multiplier, avoiding repeated size adjustments.

Set `vars.frontline_engagement.distance_priority` to `true` to enforce the assigned angle until successfully aligned once per battle, then hold position whenever the target's resolved center distance is within `tolerance`, regardless of its facing. This defaults to `false`. It also prevents following from restarting inside the outer tolerance boundary. If distance is outside tolerance, alignment still uses the configured angle; initial angular alignment is required before holding position. Failed or interrupted movement does not count as arrival; checking a pending movement destination does not count either. The caller owns `options.arrived`: alignment helpers only read it and never retain arrival state. Frontline clears `frontline_engagement.arrived` with a battle-scoped action, then sets it after successful movement or an actual-position check confirms arrival. It remains set for the rest of that battle; changing targets or configuration within the same battle does not clear it automatically. Facing the target in place remains enabled.

| Angle | Meaning, relative to the target's facing |
| --- | --- |
| `nil` / JSON `null` | Try your current direction from the target, then +45° and -45° if movement times out. Any direction at the requested distance counts as aligned. |
| A number, such as `180` | Exact angle; no alternate destination. Numeric strings also work. |
| `"rear"` | Alias for numeric `180`, using the normal positional tolerance and exact-angle timeout. |
| `"face"`, `"front"`, `"facing"` | Aliases for numeric `0`, using the normal positional tolerance and exact-angle timeout. |
| `"frontside"` | 0° ± 30°. |
| `"backside"` | 180° ± 30°. This is a positioning region, not a guarantee that positional ability requirements are met. |
| `"left"` | -90 degrees +/- 30 degrees, relative to the target. |
| `"right"` | 90 degrees +/- 30 degrees, relative to the target. |
| `"side"` | Either the left or right region. |
| `"lefter"` | -90 degrees +/- 5 degrees: a tighter left region. |
| `"righter"` | 90 degrees +/- 5 degrees: a tighter right region. |
| `"sider"` | Either tight side region: -90 or 90 degrees +/- 5 degrees. |
| `"fore"` | 0 degrees +/- 10 degrees: a tighter front region. |
| `"aft"` | 180 degrees +/- 15 degrees: a tighter rear region. |
| `"aside"` | 180 degrees +/- 100 degrees: angles 80 through 280 degrees, excluding the front 160-degree sector. |
| `"180+/-30"` | A center and half-width, from 0 through 180 degrees of half-width. |
| `"150-210"` | An arc from the first angle to the second in increasing angle order. Wraparound works: `"330-30"` crosses zero. A span of 360° permits the full circle. |

Semantic names are case-insensitive. Invalid specifications raise an error rather than silently becoming unrestricted alignment.
Negative angles rotate toward the target's left and positive angles toward its
right: `-90` is left and `90` is right. Viewed from above, those are
counter-clockwise and clockwise respectively.

For flexible ranges, a character already inside an allowed arc keeps its current bearing when correcting distance. Otherwise, a preferred angle is randomized and remembered on the executing action for the current battle scope, target, and angle specification. A later successful fallback becomes the preference. If already at the requested distance anywhere in an allowed arc, no repositioning is needed. Target movement or turning during an unsuccessful attempt defers correction to a later evaluation instead of trying arc extremes. This reduces clustering but does not coordinate character positions or guarantee separation.

On a movement timeout, alignment tries other allowed destinations, including arc endpoints. `side` can try the other side. The default total attempt budget is six seconds for flexible alignment and three seconds for an exact angle; supplying `duration` overrides it. Scheduling, polling, and movement cleanup can add some overhead. Cancellation or replacement of the movement job ends the attempt without starting another fallback. Failure returns false; success returns true. This is bounded destination retrying, not wall detection or pathfinding.

```json
"vars": {
  "frontline_engagement": {
    "angle": "backside",
    "distance": 8
  }
}
```

The frontline action still applies its existing `canAlign` checks, model-size distance handling, and failure postponement. Movement paths themselves are not constrained to remain inside the permitted arc; the arcs describe destinations. With `align2`, flexible string angles use the same retry behavior without final facing.
Both positioning imports expose `duration` and `retry_delay` under their respective variable objects. `frontline_engagement.duration` defaults to `null`, retaining `align`'s automatic budget (three seconds for exact angles, six for flexible positioning); `member_engagement.duration` defaults to three seconds. Both retry delays default to ten seconds. Durations are clamped to at least one second by `align`; retry delay controls failure postponement, not the action's frequency or a guaranteed retry time.

Frontline engagement exposes `movement_slice_min` (default 1 second) and `movement_slice_max` (default 5 seconds). Each movement slice estimates travel time as remaining straight-line distance to the destination divided by four yalms/second, clamps that estimate to these bounds, then caps it at the remaining `duration` budget. Short corrections yield sooner; longer runs continue longer before pausing to reconsider other actions. This scheduling estimate does not change Smart Move's obstruction detection or cancellation. A slice ending while progress is being made retains the route and uses `progress_retry_delay` (default 1 second) before retrying.

Sleep (both status variants), Stun, Terror, Bind, and Petrification are treated as immobilization rather than obstacles. Smart Move pauses and clears its stall/jitter history while these effects are present. If the movement budget expires after an effect interrupted the attempt, alignment retains its route and returns `immobilized`; frontline uses `progress_retry_delay` to retry. The overall time budget still applies. Ordinary walls and obstacles retain their existing handling.

For longer runs in one encounter, for example:

```json
"frontline_engagement": {
  "duration": 6,
  "movement_slice_min": 1,
  "movement_slice_max": 5
}
```

`duration` still limits the whole attempt, so an exact-angle default budget of three seconds cannot permit a five-second slice. Set both slice bounds to 1 to restore fixed one-second slices. Bounds are clamped to at least 0.1 seconds, and the maximum cannot be below the minimum. Distributed alignment uses these bounds automatically; other alignment callers use them only when supplied in their options object.

For shorter attempts in a mage's job-specific common file, set the applicable object to `{"duration": 1, "retry_delay": 2}`. These options affect alignment attempts only, not camp movement, trust engagement, or background following. They do not change action ordering or make movement asynchronous.

## General facing checks

`turn(heading)` faces an absolute heading in degrees. East is `0`, north is
`90`, west is `180`, and south is `270` or `-90`. Headings wrap every
360 degrees. Like `faceTarget`, it observes movement restrictions and can
be used from a waypoint hook. It returns true when it issues the turn.

`facing(looker, target, degreesThreshold)` returns a boolean indicating whether
the looker's heading is within the specified angle of the direction to the
target. The default threshold is 10 degrees, inclusive, matching the default
used by `facingEnemy`. Headings are Windower radians; the threshold is degrees.
The check uses horizontal X/Y coordinates and handles heading wraparound.
In actions and waypoint hooks, it reads the player's current position and
refreshes other entities by ID when available.

```lua
facing(bt, me)       -- Is the enemy facing the player, within 10 degrees?
facing(bt, me, 20)   -- Allow a wider facing angle.
facing(me, bt)       -- Is the player facing the enemy?
facing(bt, vars.frontline_engagement.anchor.position)
```

Inputs can be raw mob tables, context symbols such as `bt` and `me`, or plain
tables. The looker needs `x`, `y`, and `heading`; the target needs only `x` and
`y`. Missing/invalid geometry and coincident positions return false. Neither
entity needs an ID or must be the player. This helper only reads geometry and
does not turn or move anyone. Enemy facing can inform tank decisions but does
not establish who currently holds enmity, especially while an action fixes the
enemy's facing.

## Fixed frontline tanking position

Anchoring applies only to `battle` actions. The same frontline-engagement import
can be used in both `pull` and `battle`: pull retains normal frontline behavior
and does not capture or return to an anchor. `frontlineAnchored()` is false
outside battle, including idle and manual function contexts.

Enable a battle-start anchor for a job that should hold its starting position:

```json
{
  "frontline_engagement": {
    "anchor": {
      "capture": "battle_start",
      "return_distance": 2,
      "tolerance": 0.5
    }
  }
}
```

Place this under `vars` in that job's configuration. Shockmaw uses `battle_start`
and Urma uses the delayed mode below, each in its own `actions/lib/common/pld.json`.

Gambit captures your horizontal world coordinates when it creates the first
battle context, before executing actions. This is Gambit's transition into
battle, not necessarily your first attack. The point remains fixed for that
battle scope and zone; the next battle captures a new point. Reloading settings
can also clear the saved runtime point.

To allow normal frontline positioning first, use:

```json
"anchor": {
  "capture": "when_established",
  "capture_delay": 10,
  "return_distance": 2,
  "tolerance": 0.5
}
```

`when_established` captures the current position on the first battle-context
update at or after `capture_delay` seconds in battle (default 10; zero captures
immediately). It is a time threshold, not a check that alignment succeeded or
movement stopped. Normal frontline rules and explicit engagement calls apply
until capture, then anchoring takes over for the remainder of that battle.
An action already running can delay the context update. If a face-away happens
at capture time, the current position is still captured. The next battle starts
the delay again; if settings reload clears the point after the delay has already
elapsed, the next battle-context update captures the current position.

With the example above, displacement greater than 2 yalms triggers a return to
within 0.5 yalms. Returns can happen repeatedly in the same fight. An interrupted
return continues to use the arrival tolerance, even if already inside the
2-yalm trigger radius. `anchor.duration` optionally limits each return attempt
(default 10 seconds). Returns run through the ordinary action loop.

Anchoring replaces frontline camp returns, enemy-relative alignment, trust
approach, and following; facing the enemy remains enabled. Explicit
`frontlineEngage()` and frontline `applyEngagement()` also honor the anchor.
Face-away reactions and movement reservations take priority: return movement
waits until `movementAvailable()` permits it. No destination is recaptured
because of a knockback, reaction, or target rotation. Omit `anchor` or set it
to `null` to retain normal frontline positioning.

Set `anchor.cancel_when` to release an established anchor and resume normal
frontline positioning for the rest of the battle. It accepts one condition
expression or an array combined with AND, like `evaluateAll`. Missing or empty
conditions do not cancel. For example:

```json
"anchor": {
  "capture": "when_established",
  "capture_delay": 10,
  "return_distance": 2,
  "tolerance": 0.5,
  "cancel_when": [
    "bt and bt.valid_target",
    "bt.target_index and bt.target_index > 0 and bt.target_index ~= me.index",
    "(bt.center_distance or bt.distance) > 8"
  ]
}
```

This example requires both the enemy targeting someone else and being more
than 8 yalms from the player. The threshold is illustrative; enemy target index
is an observable targeting signal, not an enmity measurement. Use `or` inside
one expression for independent cancellation scenarios. Conditions are evaluated
when the anchor helpers run in the ordinary action loop, not on every frame;
an already-running return can finish or time out before conditions are checked
again. Cancellation clears the frontline arrival flag so normal alignment can
establish itself again. The released anchor cannot recapture within that battle,
even if the condition becomes false. The next battle or cleared runtime state
allows capture again. Explicit configuration objects may also supply
`cancel_when`; they release the same shared saved anchor.

The system publishes the captured coordinates as
`vars.frontline_engagement.anchor.position = {x=..., y=..., zone=...}`.
Treat this as a read-only runtime output, not a configured destination.
It is `nil` before capture and is cleared when the default context leaves
battle or starts a new battle awaiting capture. Cancellation retains the last
captured position for inspection during that battle; use `frontlineAnchored()`
to check whether it is still active. Editing the published snapshot does not
change the internal return destination.

For example, `distanceTo(vars.frontline_engagement.anchor.position)` measures
your distance from the saved point. To compare the enemy's position instead,
an anchor cancellation expression can use `distanceBetween`:

```lua
(distanceBetween(bt, vars.frontline_engagement.anchor.position) or 0) > 8
```

Explicit configuration objects receive their own `anchor.position` snapshot
when an anchor helper evaluates them, before `cancel_when` is evaluated. For
example, `frontlineAnchored(vars.custom_tank_position)` updates
`vars.custom_tank_position.anchor.position` from the shared saved point (or
clears it if no point exists for the current battle). Custom objects are
refreshed when passed to a helper, rather than tracked independently each tick.

`frontlineAnchored(config)`, `frontlineAnchorNeedsReturn(config)`,
`returnToFrontlineAnchor(config)`, and `frontlineEngage(config)` accept an optional
full engagement configuration (containing `anchor`, not just its inner fields).
Omitting it defaults to `vars.frontline_engagement`. For example,
`returnToFrontlineAnchor(vars.custom_tank_position)` uses that configuration's
return threshold, tolerance, and duration. Overrides use the same saved
anchor point; they do not capture a new point. Enable the desired capture mode
in `vars.frontline_engagement` as usual. `applyEngagement(config, 'frontline')`
also passes the supplied anchor configuration through.

## Immediate frontline positioning

`applyEngagement(options, model)` aligns using an object
with the same positioning fields as `vars.frontline_engagement`: distance, offset, angle, radius multiplier, tolerance,
and movement options, then faces the enemy. It runs in the calling action's
coroutine before subsequent actions; it does not wait for the frontline import's
initial delay or require you to be within melee distance first. It respects
movement reservations, reaction ownership, and effects that prevent movement.
It applies positioning rather than the import's camp or trust-engagement rules.
It does not asynchronously preempt an action already executing.

Pass `vars.frontline_engagement`, `vars.member_engagement`, or a separate configuration such as
`vars.secondary_engagement`. The supplied object is copied and is not modified;
existing `arrived` flags do not skip the requested positioning. Omitting the
arguments uses `vars.dynamic_engagement.model` (falling back to `"frontline"`)
and that model's corresponding configuration. An explicit model selects its
configuration when options are omitted. Unknown models are rejected.
`"member"` selects a living party member using `targets` and `max_distance`,
excludes yourself, accepts already being closer than distance plus tolerance,
and never forces facing or requires a battle target. `"frontline"` positions
relative to the battle target. The stock `dynamic-engagement` import supplies
both libraries and their defaults; namespace overrides still take precedence.
`frontlineEngage()` remains a wrapper
that also updates the ordinary frontline `_distance` and `arrived` state.

For one successful initial alignment per battle:

```json
"contributions": [
  {
    "slot": "battle-priority",
    "actions": [
      {
        "when": ["bt and bt.valid_target"],
        "commands": ["applyEngagement()"],
        "scope": "battle",
        "frequency": "infinity",
        "delay": 0
      }
    ]
  }
]
```

The helper returns true on successful alignment, or false and a reason on
failure. It makes one bounded attempt without marking the caller incomplete or
automatically scheduling retries. The caller owns retry policy. Ordinary frontline
rules can continue maintaining positioning afterward.

The root `boss` namespace contributes a high-priority initial attempt to both
`pull-priority` and `battle-priority`, once per phase per battle scope. It uses
action-local `with_vars` overrides to set both models' duration to five seconds.
Set `vars.setup.force_initial_positioning` to false to opt out. Normal engagement
durations remain unchanged; failure allows later actions, including healing,
to proceed instead of automatically retrying this setup action.

## Party-distributed alignment

Opt in to distributed frontline positioning with:

```json
{
  "vars": {
    "frontline_engagement": {
      "distribute": true,
      "angle": "side"
    }
  }
}
```

The leader must also be running the updated Gambit, but need not opt into
distribution. It publishes its party-slot order over IPC. Participating clients
advertise their current target, parsed arc union, and alignment distance; matching
profiles divide that allowed angular space into fractional slices in the leader's
order. Different distances or arc sets form separate groups. Party members with
no matching advertisement do not occupy a slice. Roster slots are not filtered by
temporary death or distance. Profiles and the shared roster refresh every ten seconds,
with immediate updates on changes. Reloading requests fresh profiles from peers.
Initial synchronization may take a couple of seconds;
ordinary flexible alignment remains available while no shared assignment exists.

Slices apply to the actual arc union, including custom ranges, gaps, overlaps,
and wraparound. They do not special-case names such as `side`. Exact angles and
unrestricted/nil angles bypass distribution. Following distances are unchanged.

The nearest point in the assigned slice is tried first when starting outside
the allowed arcs. Once you occupy an allowed arc, positioning prefers any part
of your assigned slice on that arc. If your slice is on another arc, your current
arc takes precedence. Movement tries the current arc's destinations before
trying other arcs. Matching party members within 1.25 yalms of each other try
the interior of their assigned slices, even after a distance-priority arrival.
Attempts share the existing duration budget and check progress
in short steps. Continuing progress or untried alternatives return to the scheduler
using `progress_retry_delay`; exhausted attempts use `retry_delay`. Cancellation
does not restart movement via an alternative.

A successful fallback is accepted for that target/profile/roster, including on
subsequent action ticks, instead of repeatedly reclaiming a blocked slice. Changes
to target, configuration, group assignment, leader, zone or action reload reset
the preference. This is destination selection, not pathfinding: walls may still
force stacking, and the travel path is not constrained to the allowed arcs.

For direct calls, pass the same options object to both
`aligned(target, angle, distance, tolerance, options)` and
`align(target, angle, distance, duration, noFace, tolerance, options)`.
`alignWithRetry` forwards its existing options object automatically.

## Sending Windower commands

`sendWindowerCommands(commands)` accepts one literal command string or a dense
array of strings. It dispatches nonblank strings in order with
`windower.send_command`, without evaluating Lua or waiting for completion.
It returns the number dispatched, or nil for an empty array/blank-only input.
Nil is not accepted.

```lua
sendWindowerCommands('input /echo Ready')
sendWindowerCommands({'input /echo Ready', 'lua c other start'})
```

## Evaluating reusable conditions


`evaluateAll(conditions, ...)` returns a boolean. A string is evaluated through the existing execution cache; an array evaluates each condition in order and stops at the first falsy result. Boolean inputs are used directly, numbers are truthy (including zero), and both `nil` and an empty array return false. Arrays must be contiguous; nested arrays are not supported. Expression errors propagate to the action guard.

Use `evaluateAllConditions(vars.idle_precondition)` for an optional reusable list of requirements. Strings returned by expressions are treated as values, not executed recursively.

`execute` remains unchanged: it evaluates every expression in an array and returns the final expression's results, rather than combining them with AND.

`evaluateAllConditions(conditions, ...)` is the optional-condition variant: `nil` or an empty array returns `true` (no restrictions). All other inputs delegate to `evaluateAll`, preserving explicit `false`, short-circuiting, argument forwarding, and validation of malformed tables. An expression that returns `nil` still fails. For example, `evaluateAllConditions(vars.idle_precondition)` permits execution when the policy is absent, while respecting a policy explicitly set to `false`.
# Short alignment attempts

The first direction receives the full configured movement budget rather than a
share divided among candidate angles. When a timed-out attempt makes progress,
the next call continues that direction. When it is blocked, untried directions
are retained for later calls. This preserves scheduler opportunities between
attempts without shortening each movement to reserve time for alternatives.

`align` returns `false, 'progress'` when its movement budget expires after making
measurable progress toward the destination. It does not try another angle or apply
its internal failure postponement in that case. Existing boolean callers remain
compatible. The engagement libraries use `progress_retry_delay` for this outcome
and `retry_delay` for other unsuccessful attempts.

`frontline_engagement.initial_delay` defaults to 2 seconds since entering battle;
set it to 0 to permit immediate alignment. Boss mage settings currently restore
the two-second delay, default frontline duration (3 seconds for exact angles,
6 for flexible angles), three-second member duration, and ten-second failure retries.
Healing still needs to precede movement: alignment returns between short attempts,
but does not interrupt an attempt when someone takes damage.

`alignWithRetry(target, angle, distance, options, noFace, successDelay)` forwards
`duration` and `tolerance` from options to `align`. On failure it postpones using
`progress_retry_delay` (default 1) or `retry_delay` (default 10). Optional
`successDelay` postpones after arrival. It returns the alignment result and reason.

`alignWithReservation(target, angle, distance, options, noFace)` positions a resolved
target under an existing movement reservation. Options include `duration`,
`tolerance`, optional acceptable `range`, `progress_retry_delay` (default 1), and
`retry_delay` (default 10). Arrival or already being within `range` returns true
and retains the reservation. Partial progress returns false, retains the lease,
and postpones briefly. Missing/invalid targets, movement-blocking statuses, and
other failures release the reservation and back off. The caller must pass nil
when target selection fails, rather than short-circuiting before the helper.

Rolls use `approachWithReservation(target, distance, options)` instead. It makes
a direct, bounded approach to the selected recipient and stops as soon as the
live raw center distance is within `options.range`. It refreshes the destination
when the recipient moves, never requests an angle, and never moves away when
already in range. `distance` is the near-side destination radius, with a small
margin inside `range` for movement arrival tolerance; model-size adjustments do
not inflate it. `duration` bounds the approach attempt. Successful approaches
retain the roll reservation for Double-Up; timeout/cancellation releases it
recoverably and uses `retry_delay`. Immobilization uses `progress_retry_delay`.
Reaction movement ownership can preempt the approach.
Callers acquire/resume reservations separately; this helper never acquires or
extends them, even when the selected target changes. Roll actions use this helper
after resolving their party anchor on each attempt.

### Enemy action in progress

`enemyActionInProgress()` returns true while Gambit observes the current battle
target readying a TP move or casting a spell. Pass a mob table, such as
`enemyActionInProgress(mob)`, to check another enemy. The check keeps working
when a reaction consumes the ability flag and clears when Gambit observes the
result or interruption. A timeout clears the state if the result is missed.

```json
"when": ["bt", "not enemyActionInProgress()"]
```

### Abyssea red proc search

For complete custom-action examples and configuration tables, see
[Abyssea interface for custom actions](abyssea.md).

The shipped red/blue actions share `vars.abyssea.weapon_proc`: exact `"red"`
selects red, exact `"blue"` selects blue, and every other value selects neither.
The default is `"none"`; nil and unrecognized values safely disable both without
an error. Set the mode explicitly for automatic search. Manual `abyssea/red/use`
and all `abyssea/blue/use*` selectors also choose their corresponding mode.
Yellow can run alongside either. All colors' observations continue updating
regardless of the selected weapon search.

The stock proc actions pass `not enemyActionInProgress()` through `is_active`.
Red and blue also check the selected weapon mode there. Each runner evaluates
`is_active` in the action context again before queued dispatch. Custom callers
can pass their own expression string, AND array of expression strings, or Lua
callback. An empty array is false.

Import `abyssea/red-proc` in battle actions to run the red search. The action file
resolves `weapon_set_name`, `weapons.LOW`/`weapons.HIGH`, shared weapon-set
fallbacks, and target allow/black lists, then explicitly supplies them to the Lua
interface. Lua does not read action variable paths. It uses the currently equipped
weapon first, then cycles through owned, job/level-appropriate configured main
weapons and their usable red WS. Main weapon changes wait for confirmation and
ability-list refresh. Empty current slots do not prevent selecting a configured
weapon. A new hint supersedes an obsolete pending rotation swap.

Swap requests appear in normal output; confirmed equipment and available-skill
checks appear at debug verbosity. The refresh delay begins when equipment is first
observed as confirmed, not when the request was queued. `refresh_delay` defaults
to two seconds; `equip_timeout` defaults to ten seconds. Both are explicit config
fields also forwarded by shipped actions from per-proc settings. Unconfirmed or
failed swaps produce an incomplete pass and retry; they are not counted as proof
that a weapon has no usable WS. Available WS waiting on TP, range, or another
readiness condition produce a deduplicated waiting message.
Successful swap requests log the
weapon name; deduplicated rotation diagnostics distinguish an incompatible
candidate pool, absent rotation weapons, and completion of a search pass.
Red and blue swap requests are spaced at least five seconds apart. If an entire
pass finds no usable WS, the search waits ten seconds before trying another pass.
The rotation retains its exhausted flag and visited weapons during this wait;
it does not keep starting passes or switching weapons while waiting.
The explicit config fields `swap_delay` and `empty_pass_delay` override these
defaults (seconds, 0 disables that delay); shipped actions forward the matching
per-proc settings. New hints, selected weapon-set changes, or external weapon
changes release the exhausted-pass wait. Passes that found usable WS retain their
normal repeat behavior, and waiting for TP does not count as an empty pass.
Every dispatched attempt advances the rotation, including
missed, rejected, and uncertain attempts. Attempt history orders one pass; it
never eliminates candidates. Another pass starts when candidates are exhausted,
so previously used WS remain eligible until a hint excludes their element or a
confirmed red stagger applies the configured completion policy.

Proc hit tracking examines all direct WS results for the exact requested monster
ID, even when that monster is not first in an area-effect result packet. Damage
and drain messages count as confirmed landing; nearby targets' hits, misses,
no-effect messages, and unknown results do not establish a hit on that monster.
Confirmed landing does not prove a proc opportunity or remove that WS from future
passes. Generic WS lifecycle completion retains its existing meaning.

External main-weapon changes are read from confirmed equipment. A detected
external swap supersedes the rotation's pending swap wait and allows two seconds
for equipment/abilities to settle, retaining the current pass's attempt history. Queued proc
WS recheck the exact main item (including bag/slot identity) and live WS
availability at dispatch, as well as the current hint/stagger state. With the
default `"stop"` policy, switching to damage gear after a confirmed red proc
does not restart the search or request further proc weapon swaps. Before a proc,
external gear changes do not disable the configured rotation.

`abyssea.runRedProc(config)` requires a configuration object and executes one
rotation step, gated to Abyssea zones unless `allow_outside_abyssea=true`. For example:

```lua
abyssea.runRedProc(vars.my_red_search)
```

The argument's fields are `enabled` (optional boolean, default true), `weapons`
(the resolved array of equipment sets or main weapons), `all_ws` (optional red WS
candidate names, default the Abyssea catalog), `on_stagger` (`stop` or
`full_rotation`), and optional `ws_allow_list`/`ws_black_list` maps. An optional
`weapon_set_name` labels the supplied list for detecting a change of sets; it
does not resolve variable paths or named lists. The optional `state` table owns
the mutable `_rotation` progress; without it, progress lives on `config` itself.
Keep that owning table persistent between calls. Fresh argument objects can
share a caller-selected `state`, while different state tables run independently.
Action files own enabling and resetting the search. A hint narrows both weapon choices and
WS choices to its element for that monster. A character with no matching candidates
does not spend TP on unrelated WS. `abyssea.weaknesses` is a fresh copy of the
current battle target's observations (an empty `red` object when none exist).
`abyssea.getWeaknesses([target])` returns a copy of
the observed encounter state, defaulting to the battle target:
`{zone, id, index, red={element, triggered, actor}, yellow={element, triggered, actor}, blue={weapon_type, triggered, actor}}`. Fields are absent until
observed; `actor` is a name, when available. State clears on observed death,
despawn, deaggro, zoning, logout, or addon unload. Switching targets retains the
other living monster's hint. Action reloads retain observations. Ordinary monsters
and notorious monsters use the same process; there is no NM-only eligibility check.

Set `vars.abyssea.red_proc.on_stagger` to `"stop"` (default) to end red weapon
swaps and WS attempts after a confirmed red stagger. Other battle actions remain
eligible. Set it to `"full_rotation"` to discard the hint restriction after the
stagger and resume all red candidates. This policy does not restore damage gear;
configure that separately. `//gbtfn abyssea/red/use` enables/restarts a manual
search after engagement. When `bypass_auto_init` is true, battle initialization
disables the search until that command is run on the character.

Observations are collected independently of discovery recording across all nine
Abyssea zones. Shared `0x02A` decoding recognizes all eight hint elements and red
confirmation, using the appropriate zone-text offsets for Attohwa/Uleguerand.
The message definitions are referenced from LandSandBoat's Abyssea `IDs.lua`
files; Altepa's light/darkness hints and red confirmation also have live capture
coverage. Exact English hint/red-confirmation text correlated within one second
to a packet naming the monster remains a fallback. Unknown numeric messages do
not constrain the rotation. A generic stagger message alone is never treated as
a red proc. The Abyssea zone gates these observations; Visitant is not required,
so buff-list availability cannot suppress otherwise valid observations. Other
content's proc mechanics remain separate.

Gambit shares new observations over IPC with nearby clients in the same zone;
receivers verify the monster ID/index and never rebroadcast received updates.
This lets party members narrow their local search even if only one sees a hint.
Red, yellow and blue have separate hint and confirmation state on the same
observation interface.

Abyssea methods live on the `abyssea` object. The shipped actions store settings
in `vars.abyssea`; custom actions can supply any configuration location.

### Abyssea yellow proc search

All three proc runners accept `allow_outside_abyssea = true` for testing
weapon/weapon-skill and spell cycling elsewhere. It defaults to false. The
shipped actions pass `vars.abyssea.allow_outside_abyssea` to each runner, so one
shared setting enables this for red, blue and yellow. Hint and stagger detection
remain restricted to Abyssea; normal target, readiness and equipment checks
still apply. Red/blue mode selection and yellow initialization work as usual.

`abyssea.runYellowProc(config)` requires an explicit configuration object and runs
only in Abyssea zones unless `allow_outside_abyssea=true`. Required `spells` is an array of candidate spell names.
Optional fields are `enabled` (default true), `on_stagger` (`stop`, the default,
or `full_rotation`), `state`, `tools`, and `ws_allow_list`/`ws_black_list` target
maps (the same target filters as red). Without `state`, mutable `_yellow_rotation`
progress lives on the config itself. Keep the supplied state/config persistent;
red and yellow progress have separate fields even when sharing an owner table.

```lua
abyssea.runYellowProc({
    spells = vars.my_candidates,
    state = vars.my_search_state,
    on_stagger = 'stop'
})
```

The action file owns day selection and candidate lists; Lua never reads an action
variable path or invokes a named action function. The shipped `abyssea/yellow-proc`
actions preserve automatic yesterday/today/tomorrow initialization and the manual
`abyssea/yellow/show`, `use-today`, `use-yesterday`, and `use-tomorrow` functions.
`//gbtfn abyssea/yellow/use` initializes the combined yesterday/today/tomorrow pool
and resets yellow rotation progress. It shares the automatic initialization macro
and suppresses routine function lifecycle messages. It does not select or change
the red/blue weapon-proc mode.
Automatic initialization obeys `bypass_auto_init`; initialize manual pools after
engaging. Changing the selected spell-pool table or resetting `_yellow_rotation`
starts a new pass. A day change alone does not replace the pool mid-encounter.

Hints narrow candidates by the spell resource's actual element, including songs
such as Ice Threnody (fire element). If casting cannot proceed, a deduplicated
`YELLOW PROC waiting:` notice identifies readiness, range, or dispatch problems.
Routine active-action waiting appears only at debug verbosity.
The search skips spells that cannot currently
be cast, including cooldown, MP, job, learned-spell and assigned Blue Magic checks,
so an unavailable first candidate does not block ready candidates. Started casts
advance the pass; completed, interrupted and resisted/no-effect attempts are
eligible again on later passes. Requests that never start are not counted as
casts: search waits three seconds before another dispatch attempt and defers that
candidate for six seconds. Busy casting/ranged state suppresses new attempts.
Neither execution completion nor
damage is treated as proof of a yellow stagger. Only yellow confirmation stops
yellow search; red confirmation does not. With `full_rotation`, confirmation
removes the hint restriction and continues the supplied pool.

Ninjutsu is cast through the normal spell lifecycle rather than fire-and-forget
named functions. `tools[spellName] = {items={...}, bags={...}}` describes inventory
tools and optional toolbags. The search can open a configured usable bag when
inventory space allows, wait for inventory to update, and recheck tools. Missing
tools do not block other ready spells. The shipped action supplies the existing
Ni spell/tool mappings; the imported standalone ninjutsu functions remain
available for manual use. Configure any desired instruments or other casting
gear through ordinary spell event rules.

Both preparation and queued spell dispatch recheck the intended monster and
current yellow hint/stagger state. A new hint can cancel a queued spell outside
its element; a confirmed yellow stagger cancels queued search casts under `stop`.
Already dispatched casts cannot be recalled. Yellow hints and confirmation are
shared over IPC, so a hint received only by its caster can filter other clients'
searches. New hints and confirmed staggers print immediate `[abyssea]` messages
with the monster, element or triggering actor when known, and `[IPC]` for remote
observations. Red and yellow use the same `COLOR PROC search: element (monster).`
and `COLOR PROC confirmed on monster by actor.` wording. Confirmation is emitted
once by detection rather than repeated by the search loop. Duplicate
packet/text/IPC observations do not repeat these notices;
they are independent of whether a search action is currently running.
Live fixtures cover the fire hint on Sharabha and Stonega III yellow
stagger on Ansherekh; tests exercise the common offsets in all nine Abyssea zones.

### Abyssea blue proc search

`abyssea.runBlueProc(config)` requires an explicit configuration object with an
`all_ws` array containing candidates from one or more time windows. Other fields
match the red interface: `enabled`, `weapons`, `weapon_set_name`, `state`,
`on_stagger`, `ws_allow_list`, and `ws_black_list`. The helper is gated to Abyssea
unless `allow_outside_abyssea=true`;
it does not read action variable paths or choose time windows. State is stored in
`_blue_rotation` on `state` or the supplied config, independently of red/yellow.

Import `abyssea/blue-proc` to use the shipped pools. Automatic initialization
selects the current window at the beginning of battle actions, then freezes it:
06:00–13:59, 14:00–21:59, or 22:00–05:59. Weapon swaps and advancing the clock do
not change that selection mid-encounter. This is initialization time, not a
reconstruction of the monster's original claim/pop time. If initializing late,
the manual selectors can choose a different window:

```text
//gbtfn abyssea/blue/use
//gbtfn abyssea/blue/use-now
//gbtfn abyssea/blue/use-previous
//gbtfn abyssea/blue/use-next
```

`use` combines all three pools. `use-now` selects only the current window;
previous/next select the window eight hours earlier/later. All selectors enable
search and reset rotation progress. With `bypass_auto_init`, run a selector after
engaging. The action resolves configured per-proc/shared weapon sets before
passing an explicit config, just as the red action does.

Blue hints filter by weapon type (`weapon_type`, such as `great sword` or
`archery`), using the weapon-skill resource's skill ID. Unknown hint values do not
narrow the search. Red and blue share equipment confirmation, external-swap
settling, repeated passes, and intended-target WS result handling. Configured
sets may use `main`/`sub`, or `range`/`ammo`. Already equipped ranged weapons are
considered as well as the main weapon. Ranged attempts require ammunition and
guard both weapon and ammo identity at dispatch. Empty main equipment can expose
hand-to-hand candidates when the character's live ability list permits them.

Only blue-specific inability-to-use-special-attacks confirmation completes a
blue search. `on_stagger="stop"` (default) stops further rotation/attempts;
`full_rotation` removes the weapon-type hint restriction while retaining the
supplied time pool. Red/yellow confirmations do not stop blue. Detection and IPC
messages use the same wording and duplicate suppression as the other colors.

Blue packet IDs/type parameters are based on the Abyssea zone message reference
definitions, including Attohwa/Uleguerand's different offsets. Unit tests exercise
all types/zones, time boundaries, IPC, ranged ammo guards and completion policies.
There is no live blue discovery fixture yet; capture a blue hint and successful
stagger using the existing recorder to verify in-game behavior.

### Weapon-skill execution results

`local completed, result = useWeaponSkill(name)` waits for execution and returns
the existing completion boolean plus a result object. A completed miss returns
`true` with `result.completed == true` and `result.missed == true`. Inspect
`result.landed` when the effect on the requested target matters. Result fields
include `outcome`, `target_id`, `completed`, `interrupted`, `failed`, `cancelled`,
`dispatched`, `started`,
`timed_out`, `effect`, `landed`, `missed`, `no_effect`, and per-target `results`.
Failure, cancellation, and timeout preserve their execution outcome independently
of effect classification. Range rejections are failures, not confirmed misses.
The shared observer classifies target effects once for both waits and post events.
Abyssea's internal strict landing option affects its success boolean, while the
returned execution outcome remains separate. Other callers retain completion
semantics and can optionally consume the second result value.

### Multi-stage compilation

`compileMultiStage(config)` prepares a multi-stage weapon-skill plan without
checking combat readiness or selecting a weapon skill. It returns `true` for a
valid nonempty stage list, including when the cached plan is current, and `false`
when no stages are defined. Errors use the normal action error handling.

The `ws/multi-stage` library includes an `on_load` action named
`multi-stage-compile` after its settings initialization. The existing opener and
closer checks still compile on demand and refresh plans after roster or
capability changes. Initial compilation may exclude characters whose capability
replies have not arrived yet; later evaluation refreshes the plan. Loading actions
run when automation is enabled and eligible to process them.

### Explicit battle-target selection

`engage()` attacks the current cursor target when idle. Pass an enemy object or
ID to `engage(target)` to attempt engagement directly. It still respects
movement-blocking reactions and the normal target and range checks.

setBattleTarget(mob, engage) accepts a mob object or numeric entity ID. The optional engage flag defaults to true for the existing acquisition behavior. Passing false updates only Gambit's tracked battle target when the pending request is processed: it does not change the cursor, issue an attack, broadcast a target, or run the legacy acquisition waits. Invalid/dead targets are rejected. Use explicit phase-gated engagement actions afterward; if switching away from a currently attacked enemy, disengage explicitly before selecting the new one.
