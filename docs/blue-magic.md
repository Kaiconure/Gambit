# Blue Magic preparation

On BLU or /BLU, run `//gbt events sg` to capture your current gear and spells
together. Use `//gbt blu save` for just the spells. Both write a new file under
`settings/players/<player>/data/<main-job>-<timestamp>.vars.json`.
Gambit captures gear immediately and saves assigned spells in slot order,
skipping gaps. Casting cooldowns have no effect on the export. To accommodate
addons that fill one slot at a time, Gambit waits for 1.5 seconds of unchanged
spell readings and reports the saved spell count. If the list keeps changing
for 45 seconds, the export stops without writing a file. Your active
configuration stays unchanged.

Copy `blue_magic` alongside `gear` under `vars` in an event vars file. Put the
most important spells first. Use the **main job** in the filename, for example
`settings/players/<player>/events/blu.vars.json` for BLU or
`settings/namespaces/<namespace>/events/run.vars.json` for RUN/BLU.

```json
{
  "vars": {
    "blue_magic": {
      "spells": ["Cocoon", "Blank Gaze", "Jettatura"],
      "preserve_existing": true
    }
  }
}
```

To give Geist Wall first priority in a child namespace, add this to its
corresponding event vars file. Use `array.append(spells)` for lower priority.

```json
{
  "vars": {
    "blue_magic": {
      "array.prepend(spells)": ["Geist Wall"]
    }
  }
}
```

## How spells are selected

1. Gambit checks each name in order against learned spells, BLU level, available
   slots and points. It reports duplicates and skipped spells and continues down
   the list. A cheaper spell can still fit after an expensive one is skipped.
2. By default, Gambit keeps as many other assigned spells as will fit. It prefers
   lower point costs, then earlier slots for ties. Put spells needed for a trait
   in your priority list to protect them.
3. Selected spells stay in their original slots. Gambit removes only displaced
   spells and fills available slots one at a time, checking each change.

**Setting `preserve_existing` to `false` removes all extras** when at least
one configured spell qualifies. A missing, empty or wholly unusable list leaves
the set alone. Use `"disabled": true` to turn off an inherited setup.

## Applying and checking a set

Loading events, including after job changes and `//gbt events reload`, queues
the enabled list automatically. Gambit waits for idle and stable job data.
It leaves later manual changes alone until another load or explicit apply.
AzureSets is optional. Avoid having two addons change spells at the same time.

| Command | Effect |
|---|---|
| `//gbt blu status` | Show current assignments, point and slot usage, pending work and cooldown |
| `//gbt blu check` | Preview the already loaded list, including skips, preserved spells and slot changes |
| `//gbt blu apply` | Queue another pass using the loaded list |
| `//gbt blu save` | Export just the current spell list |

`check` neither reads edits from disk nor cancels queued work. If a slot changes
unexpectedly or a write repeatedly goes unconfirmed, Gambit stops. Earlier
changes remain in place. Inspect `status` before retrying.

Gambit's `canUseSpell` waits 60 seconds after the last confirmed assignment
change before allowing Blue Magic. An unchanged set starts no timer. The timer
tracks Gambit's own writes in the current addon session. It cannot reconstruct
changes made manually, by another addon or before an addon restart.
See the [Blue Magic action helpers](functions.md#blue-magic).
