# Channels: continuous mixes of one or more genres and instruments (design)

Status: **design; phases 1-3 built** on `feat/channels` (2026-10-21, see §8 for where the build differs). Decisions taken with the user: all four phases of §6; the wheel changes
channel and push toggles mixing (§3); LLM-composed tracks come from an agent outside the app, the app never calls a model (§5).

A **channel** is a named, saved definition of a kind of music ("deep trance", "rave + industrial",
"bossa on nylon guitar and flute") that the app mixes continuously. You tune to a channel the way
you tune a radio: the two decks keep handing off tracks that fit it, until you tune away or stop.
Anything you can ask for in electronic music is a channel; so is a non-electronic one.

It joins what the app already does into one idea:

| today | in a channel |
|---|---|
| `dj_generate` (genre, seed, structure) | a **generated** source: the generator, constrained to the channel's genres and instruments |
| `dj_compose` / `dj_inspired` (LLM-written raw tracks) | a **composed** source: a pool of saved rolls the channel draws from and a producer keeps topped up |
| `dj_import`, saved compositions, sets | a **library** source: anything saved, filed under the channel |
| Wander (one deck, one move per phrase) | steering inside the channel |
| Auto-mix (two decks, phrase-boundary hand-off) | the engine that plays the channel |
| `dj_set auto` / the `dj` agent | one way to fill and steer a channel, not the only one |

## 1. What a channel is

```
Channel {
  id, name
  genres:       [genre ids]            // the pool of families it hops between (Wander.neighbours inside it)
  instruments:  {role: [instrument]}   // allowed picks per role; one entry = locked (the existing instruments lock)
  palette:      palette id?            // optional, the existing palette
  tempo:        {min, max}             // hand-offs stay inside it; the mix's ±6 % window still applies
  key:          free | fifths | pinned(root, scale)
  energy:       flat | arc(bars) | rise // shape over a run of tracks (SetPlanner's cost already scores energy)
  structure:    structure ids?         // generator structures it may use
  sources:      [generated, composed, library]  // with weights
  layers:       bool                   // loop layers (vocal/riser/impact) on raw tracks, the existing feature
  pool:         set slug               // where its composed and library tracks live (a DJSet)
}
```

A channel is data, stored beside sets (`…/dj-vevr-se/channels/<slug>.json`, `$DJ_CHANNELS_DIR`), and
a request in words becomes one: "any trance and psytrance on supersaws, fast" → genres
`[trance, …]`, instruments `{melody: [supersaw]}`, tempo 138–150. The `dj` agent (or this session) does that
translation and writes the channel; the app only reads channels.

## 2. How it plays

- **Tune** is a poke (`DeckAction.tune(channel)`), journaled and replayed like every other. Tuning sets
  the channel on the mixer (like `AutoMixState.settings`) and turns auto-mix on with the channel as its
  rule. Tuning away (or `tune(nil)`) leaves auto-mix as it was configured by hand.
- **Next track** is `AutoMix.plan` generalized to `ChannelPlan`: pick a source by weight; a *generated*
  pick is Wander's seed / instrument / genre move restricted to `genres` and `instruments`; a *composed* or
  *library* pick is the next unplayed entry of the pool whose tempo/key fit the playing track
  (SetPlanner's cost, reused). A pool miss falls back to *generated* so a channel never goes quiet.
- **Hand-off** is auto-mix's: prepared a phrase ahead on the idle deck, started on a phrase boundary,
  mix-in/mix-out, crossfade over `bars`, deck roles swap. Nothing about the hand-off changes.
- **Determinism:** the pick is a pure function of (channel id, playing track's CID, hand-off counter), as
  auto-mix's is. Composed tracks are content-addressed files, so a replay loads the same CIDs.
- **Tempo outside the window:** a pool track too far from the playing tempo is not picked for a blend;
  the channel may take it only as a **cut** at a phrase end (the outgoing deck brakes or drops out, the
  incoming starts clean). Channels with a wide tempo range say so (`cuts: true`).

### Lessons from live use that this must get right
These were found by running a hand-rolled version of this from outside the app (2026-10-21):

1. **State hygiene on every hand-off.** A deck left flagged "mixing out" had its rhythm parts muted on the
   next load, so a track played without drums. A hand-off must end with the outgoing deck's mix flags,
   role mutes, pitch, EQ and FX in a known state, and a load must start from one.
2. **Pitch and EQ carry over.** Sync leaves the deck's pitch at its stretch. The next load inherits it, so
   a 125 BPM track played at 134 and a 100 BPM track at 108. A channel resets pitch to 0 and EQ to flat
   on the idle deck before its track starts, unless the performer moved them since the last hand-off.
3. **A controller touch means "hands on".** A fader, pitch, EQ or FX touch pauses the channel's moves for a
   phrase (auto-mix's existing steering rule), and a channel never writes a control the performer holds.
4. **No probes.** Reading state must never move a control. (`dj_state` is the read.)
5. **Timing is the app's clock,** never an agent polling: hand-offs were late and macros missed their bar
   whenever an agent fired them.

## 3. Controller

Reuses the browser section that Wander already owns (`mixer.browserPush`, `mixer.browser`,
`mixer.shiftBrowser`, `Wander.swift`). All of it is `[MIXXX]`, never captured on this unit, so the same
caveat applies (verify live before leaning on it).

| control | tuned to a channel | today (no channel) |
|---|---|---|
| browser **wheel** | **tune**: next / previous channel, like a radio dial (the new channel takes over at the next phrase boundary; the wheel pauses the channel's own moves for a phrase, as it pauses a wandering deck) | `seedStep` on the playing net |
| browser **push** | channel on/off: the same "autonomous or not" toggle as wander | wander on/off on the focus deck |
| **SHIFT** + wheel | hand-off length (4 / 8 / 16 / 32 bars), like it sets wander pace | `wanderPace` |
| **SHIFT** + push | skip: hand off to the channel's next pick now (`autoMixNow` for the channel) | unbound |

Decided with the user 2026-10-21: the wheel changes channel; push toggles mixing. With no channel tuned the
wheel keeps its seed-step job, so tuning is also what changes the wheel's meaning (the strip shows which).

The mixer foot gets a channel strip beside AUTO: the channel's name, its source and the next pick
(`B: trance · seed 512 · ready`), prev/next channel.

## 4. MCP and the agent

- `dj_channel`: `list`, `show`, `save {definition}`, `delete`, `tune {id}`, `status`, `skip`, `queue`
  (the pool's unplayed picks), `add {composition id}` (file a track under a channel).
- `dj_perform` gains `tune {channel}` and `channelStep {delta}` (documented, per
  `ControlTests.everyPerformOpIsDocumented`); `dj_state.channel` reports the tuned channel and its next pick.
- `dj` agent: gains the channel tools. Its job moves from driving hand-offs to **defining channels and
  topping up their pools**; the app does the timing.

## 5. Producing tracks for a channel ("any electronic music")

Three tiers, cheapest first, so a channel never depends on the expensive one:

1. **Generated** (free, deterministic): the generator's 19 genres, locks and instruments. Covers most requests.
2. **Composed** (an LLM writes a roll): for what the generator can't say (a specific mood, an instrument
   set, "Matrix-style"). A **producer** — the `dj` agent, or a small process — writes rolls into the
   channel's pool ahead of need. Every roll passes a checker before it is filed: schema, notes in key, bass
   root matching the chord on each downbeat, a build before each drop, roles all sounding (the checks in
   `llm-harness/trackgen`, which also found the lower-cost models close on schema and chords but weaker on
   staying in key; **nobody has listened to those results**, so treat them as a filter, not a verdict).
   The roll is repaired once with the checker's findings, then filed or dropped.
3. **Library** (already saved): compositions, imports, sets, filed under a channel.

The producer runs outside the app (a long-running agent, the "next step" noted in CLAUDE.md), reads the
pool depth through `dj_channel queue`, and writes with `load:false`. The app never calls a model.

## 6. Build order

1. `Channel` model + store + `tune` poke + journal replay; `ChannelPlan` over the *generated* source only
   (genres and instruments constraints); state-hygiene fixes in the hand-off; tests (determinism,
   replay, locks, the §2 lessons as regression tests).
2. Browser bindings and the mixer-foot strip; `dj_channel`, `dj_perform` ops, `dj_state.channel`.
3. Pool sources (composed + library) in `ChannelPlan`; tempo/key fit; the cut transition.
4. Producer: agent definition update, the roll checker as a reusable tool, queue depth policy.

## 7. Open questions
- Does tuning replace auto-mix's own settings or stack on them? Proposed: stack; the channel supplies the
  rule, the performer's bars/every settings still apply.
- Should a channel be allowed to be non-electronic? Proposed: yes; the genre list is the generator's, and
  a channel with only composed/library sources has no genre constraint.
- A channel that uses both decks' locks: proposed that a channel's `instruments` are applied as the
  existing instruments lock on both decks for the length of the tune, restored on tune-away.

## 8. What the build does differently (phases 1-3, 2026-10-21)

Built on `feat/channels`: §1 model and store, §2 tune / plan / hand-off / hygiene, §3 controller, §4
`dj_channel` + `dj_perform` ops + `dj_state.channel`, and phase 3's pool sources, tempo / key fit and the
cut. Phase 4 (the producer) is not here. `CLAUDE.md`, "## Channels", is the reference; this is where the
build departed from or filled in the design above.

- **`tune` carries the whole channel and the pool.** `DeckAction.tune(channel:pool:)` records the
  definition and the pool's entries (id, name, source, tempo, key, energy), not a name, so a replay needs
  neither the channel file nor the set. `dj_perform tune {channel: id}` is resolved to that before the
  poke. `channelStep {delta}` (the dial, and the wheel) resolves against the app's store at the time, so
  a *replayed* wheel turn depends on the store as it is then (the MIDI is what is recorded).
  `channelAdd {entry}` is the third poke: a track filed in the live pool.
- **A change of channel waits for a phrase boundary; the first tune does not.** The first tune is at once
  (it turns auto-mix on). Dialing from one channel to another is pending until the playing deck *enters* a
  phrase boundary (the first service tick of that bar), and pauses the channel's own moves for a phrase;
  the pause is auto-mix's (8 quiet bars). With nothing playing there is no boundary: it applies at once.
- **Pool = a `DJSet`.** The pool is the channel's `pool` set (default its id) of saved compositions.
  *Composed* = `dj_compose` / `dj_inspired` rolls, *library* = anything else saved (imports). `dj_channel
  add` files into the set; a track another tool filed into the set joins the live pool within 4 s.
  A set's plan, slots and cursor are not used; the order is only a tie-break by id.
- **Pool pick = `SetPlanner.cost` plus hard filters.** Cost is `SetPlanner.cost` against a slot made from
  the channel's energy shape for this hand-off, the playing tempo and the playing key; tempo inside the
  channel's window and reachable on the fader (1× ½× 2×), and the key rule (`fifths`, pinned), are
  filters, not costs. A cut costs one more than a blend. `energy: arc(n)` is read as *n hand-offs per
  arc* (the doc said bars; the pick happens once per track). `flat` aims at 0.6.
- **Tempo window.** The doc's "±6 % window" is auto-mix's real one: the pitch fader's ±8 %
  (`Deck.tempoMatch`, unclamped). A genre whose tempo is outside the channel's `tempo` is not excluded:
  its spec gets a `bpm` override into the window (`TrackSpec.extra["bpm"]`).
- **Instruments are pinned into the spec, not applied as deck locks** (the §7 proposal). Every generated
  spec carries the channel's pick for each listed role in its `tracks` override (the one the walk made if
  it is on the list, else a deterministic draw), and the walk's instrument moves use the list as their
  options, so nothing needs restoring on tune-away and the decks' own locks stay the performer's.
- **A cut drops out; it does not brake.** The incoming deck starts clean at its own tempo on the
  hand-off bar line and the outgoing deck stops there (no mix-out tail, no fade). A vinyl brake on the way
  out is not built.
- **Hygiene is on only while a channel is tuned.** Plain auto-mix is byte-for-byte what it was (its
  regression tests are unchanged and green). `Deck.isMixingOut` is the one change that applies always: a
  stopped or paused deck no longer reads "mixing out" (the stopped project still carries the tail).
  "Hands on" is any `param` / FX / sync poke or surface touch of that control since the deck was last
  tidied, and expression touches (fader, pitch, EQ, filter, FX) pause a *tuned* channel for a phrase,
  where for plain auto-mix they still never do. A channel mute and `autoGain` are not hands-on.
- **Tuning does not start a deck.** With nothing playing a tuned channel waits ("start a deck"), as
  auto-mix does. No auto-start from silence.
- **Not in a channel hand-off:** Wander's layer moves and `layers: true` are carried in the definition for
  the producer but the hand-off does not add loop layers.
- **Verified here without hardware:** the routing of the four browser controls (tests send the MIDI the
  profile would decode), everything offline (hand-offs, cuts, hygiene, replay to the byte). **Not
  verifiable here:** that the unit's browser encoder / push send what the profile assumes (all `[MIXXX]`,
  never captured), the real audio of a hand-off and of a cut, and the strip's layout in the live window.
