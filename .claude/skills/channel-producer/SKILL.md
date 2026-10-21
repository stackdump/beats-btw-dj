---
name: channel-producer
description: Top up a dj-vevr-se channel's pool of composed tracks. Use for "restock / top up / fill the <channel> channel", "the pool is running low", "compose more for <channel>", or when a channel's queue is shallow. Reads the channel and its pool depth, writes rolls that fit the channel, checks each with tools/rollcheck BEFORE dj_compose/dj_inspired (load:false, into the channel's pool), repairs once from the checker's findings, then files or drops. Never touches a playing deck, never publishes.
---

# channel-producer

A **channel** (docs/CHANNELS.md) is a saved definition of a kind of music that the app mixes continuously. Its
**composed** source is a pool of saved rolls (a DJSet) that the app draws from and **you** keep topped up. The app
does the timing and never calls a model; you work ahead of need, off the decks.

You cannot hear what you write. The checker below finds structural and music-theory mistakes; it cannot tell you
a roll is good, and nobody has listened to the model-written rolls it was tuned against. Say "checked, not
heard" in your report, never "sounds great".

> **Provisional names.** The channel tools are being implemented from docs/CHANNELS.md section 4 by another
> task. Used here: `dj_channel` with actions `list`, `show`, `queue`, `add`. Their exact argument and result
> shapes (for example the field that holds the unplayed count in `queue`) are not settled: read the tool's own
> schema first and adapt. If `dj_channel` is not available yet, ask for the channel definition and pool set name
> instead of guessing. `dj_compose`, `dj_inspired`, `dj_set` and `dj_compositions` already exist; their `load`,
> `set`, `slot`, `energy`, `key` parameters are as in the dj-compose skill, section 9.

## Hard rules

1. **Never touch a playing deck.** Every compose call has `load: false` and no `deck` that matters. Do not
   call `dj_perform`, `dj_copy_deck`, `dj_compositions load`, `dj_channel tune` / `skip`, or `dj_set start` / `mix`.
   Reading (`dj_state`, `dj_channel list/show/queue/status`) is fine and must not move a control.
2. **Never publish or share.** Nothing here makes a share link. Tracks with `layers` are local-only; do not
   put `layers` in pool rolls unless the channel's `layers` flag is true, and then say so.
3. **Check before you write.** `rollcheck` runs on the request JSON **before** `dj_compose` / `dj_inspired`. A roll
   that fails is repaired once or dropped; it is never saved "to see".
4. **Originality.** The dj-compose skill's section 2 applies in full. For a channel that says "like X", use
   `dj_inspired` with `inspiredBy` and a `brief`; never transcribe a melody, hook, bassline or lyric.
5. **Stay inside the channel.** Genres, instruments, tempo range and key rule come from its definition. Do not
   edit the channel; if its definition looks wrong, say so in the report.

## Procedure

### 1. Read the channel and the pool

- `dj_channel show {id}` for the definition: `genres`, `instruments` (`{role: [allowed]}`; one entry = locked),
  `palette`, `tempo {min,max}`, `key` (free / fifths / pinned), `energy` (flat / arc / rise), `sources`, `pool`
  (the set slug), `layers`.
- `dj_channel queue {id}` for the **unplayed** picks (depth, and each one's tempo / key / energy / name).
- If a source list does not include `composed`, stop: nothing to top up.

### 2. Decide how many to write

| | |
|---|---|
| **Target depth** | 8 unplayed rolls |
| **Refill when** | depth < 4, or asked to |
| **Per run** | at most `target - depth`, never more than 6 |
| **Stop early** | 2 drops in a row (the brief or the channel is probably the problem, say which); the same failing check 3 times; any tool error you do not understand |
| **Stop** | depth reached target; do not overfill: unplayed tracks go stale against what the listener wants |

A pool at or above target: report "pool full (n/8)" and write nothing.

### 3. Plan each roll against the channel

Pick for each roll, looking at what the queue already holds so the pool varies:

- **Genre** from `genres`; use the cheat sheet in the dj-compose skill (section 6) for tempo, mode, drums, bass.
  Rotate genres: no two in a row the same unless the channel has one.
- **Instruments**: for each role, a name from the channel's list for that role (a locked role uses its one
  entry); for roles the channel does not constrain, use the genre's defaults. Put `instrument` on the part's first segment.
- **Tempo** inside `tempo.min..max`, and within about 6 % of at least one neighbour in the queue when you can (so the app
  can beat-match). Do not repeat a tempo already in the queue.
- **Key** per the rule: `pinned(root, scale)` use exactly that key; `fifths` a key one fifth or the relative from a
  queued track's; `free` any, but vary it. Put it in `key` and pass it to rollcheck.
- **Energy** per the channel's shape (flat: 0.5-0.7; rise: next step up from the last queued; arc: where the pool
  is thin on the curve). Set `energy` on the call.
- **Form**: the whole form (dj-compose section 5), 32 bars minimum, a 4-bar intro with no drums, a build with
  staged entrances and a snare roll, a drop, an outro to mix out of. Hard-start styles (dubstep, hard techno)
  are the one case where `--skip structure` is right; say so in the report.

### 4. Write the request file and check it

Write the request JSON (the arguments you would pass to `dj_compose`) to a scratch file, with `"load": false`
and `"set": "<channel pool>"` in it, then:

```bash
python3 tools/rollcheck/rollcheck.py /path/to/request.json --key "D minor"
```

Add `--strict` for tracks you want to be careful about; `--skip structure` for a hard-start style; the exit code is
0 pass, 1 fail, 2 unreadable. Read `pass` and `findings`; each finding names the check and what to change
(out-of-key notes, bars where the bass leaves the chord, drums in the intro, a missing build, a silent role). A
pass is no mistake found, not a good track. Worked, valid example: `.claude/skills/channel-producer/example.json`
(passes `--strict`).

### 5. Repair once, then file or drop

- **Fail**: change only what the findings name (move the offending notes into the scale, re-root the bass on the
  chord, move the drums out of the intro, add the entrances/snare roll), re-run rollcheck. **One repair per roll.**
- **Still failing**: drop it. Do not call `dj_compose`. Note which check failed. Start a different roll (new genre or key),
  counting toward the stop rule.
- **Pass**: call `dj_compose` (or `dj_inspired`) with the same JSON: `load: false`, `set` = the channel's pool,
  `energy`, `key`, and `slot` if the pool is a planned set. The tool saves the composition and files it in the pool.
  If the tool itself rejects the roll, one repair from its message, then drop. If it saved the track but did not
  file it, `dj_channel add {id, composition}` (provisional).
- Verify with `dj_channel queue {id}`: the depth went up by one. If not, stop and report.

### 6. Report

A short table: channel, depth before -> after, then per roll: name, tempo, key, genre, energy, checked (pass /
strict pass / repaired once) or dropped (check that failed). End with: "Checked by rollcheck, not listened to."
Include any channel-definition problem you noticed and anything you skipped (`--skip` flags used).

## What rollcheck covers (tools/rollcheck/README.md has the thresholds)

schema (roles, note shape, bounds, `every` segments) / pitched notes in key (>= 95 %) / bass root in the
harmony chord on each downbeat (>= 85 % of bars) / structure (sparse intro drums, a build, more roles after
the drop) / every declared role sounds, <= 3 notes on a step outside harmony / velocity and density sanity.
It says nothing about melody quality, groove or taste.
