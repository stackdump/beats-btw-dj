# rollcheck

Scores a `dj_compose` / `dj_inspired` request **without audio**. Python 3 standard library only.

```
python3 tools/rollcheck/rollcheck.py request.json            # JSON report on stdout
python3 tools/rollcheck/rollcheck.py a.json b.json --quiet   # one PASS/FAIL line each
python3 tools/rollcheck/rollcheck.py - < request.json        # stdin
  --strict                  tighter thresholds, warnings fail
  --key "A minor"           supply/override the key (e.g. the channel's pinned key)
  --skip chord,structure    skip checks (key, chord, structure, roles, density; schema cannot be skipped)
  --set inkey_pct=90        override one threshold
make test-rollcheck         the unit tests (also part of `make test`)
```

Exit codes: 0 every check passed, 1 a check failed, 2 unreadable input or bad flags. A saved composition file
(`…/compositions/*.json`, which wraps the request in `request`) is accepted as well as a bare request.

The report has `pass`, `score` (checks passed / checks run), `checks` (one object per check with its numbers and
`status`: pass / fail / skipped) and `findings` (`{check, severity, message}`; the messages are written to be fed
back to the model that wrote the roll for a repair).

## What it can and cannot say

It finds **structural and music-theory mistakes**. It cannot tell whether a roll sounds good, groovy or boring.
Nobody has listened to the model-written rolls it was tuned against (Gemini outputs in `llm-harness/trackgen`), and
the four reference rolls it must pass are hand-written Claude rolls that were themselves not auditioned for taste.
A pass is a filter, not a verdict.

## Checks and thresholds

A check fails when it has an `error` finding. A warning fails only under `--strict`. Overall `pass` = every check that ran passed.

| check | what | default | `--strict` | why this number |
|---|---|---|---|---|
| schema | roles, `[step, midi, dur?, vel?]`, ints, midi 0..127, vel 1..127, `steps` 1..1024, `from < until <= steps`, `every` > 0, no note past `until` without `every`, tempo 30..300, `every` segments expanded the way the app does | no errors | no errors, no warnings (unknown instrument, steps not whole bars, pattern note past `every`) | A schema error makes `dj_compose` refuse or play the wrong thing. Unknown instrument is only a warning because the skill's list can lag the app. |
| key | pitched notes (bass, melody, harmony, arp) in the stated key's scale (major, minor, modes, harmonic/melodic minor); lists the offending notes | >= 95 % | 100 % | In the Gemini run the models averaged 92-96 % and 2-6 of 12 files were fully in key: chromatic slips are the commonest model error. 95 % lets one passing note through but rejects a section in the wrong key. Jazz/bossa uses chromatics on purpose: `--set inkey_pct=90`. |
| chord | per bar: lowest bass note sounding on (else first starting in) the bar vs the pitch classes of the harmony chord sounding on the downbeat (else starting in the bar). Only bars with both are counted. | >= 85 % of bars | >= 95 % | Gemini: 75-96 %. The reference rolls: 100 %. 85 % tolerates a passing-tone bar or two in a 32-bar form, not a bass line in another progression. Needs bass and harmony; skipped otherwise. A bass sustained from the previous bar counts. |
| structure | (rolls of 8+ bars) intro (first min(4, bars/4) bars): drums absent or sparse; a build: the role count rises by >= 2 over the form; the first drop is the first bar after the intro with >= 3/4 of the peak role count; before it the role count or note density rises, or the snare rolls (>= 8 snare notes in the 2 bars before); more roles active in the 4 bars after the drop than in the 4 before | intro <= 8 drum hits/bar on <= 2 drum roles | no drums in the intro | "Role" = roles with a note sounding in the bar. 8 hits/bar and 2 roles is a four-on-the-floor kick plus offbeat hats at most. Rolls shorter than 8 bars are loops and skipped. Styles that start hard (dubstep, hard techno) fail by design: `--skip structure`. |
| roles | every role in `parts` produces notes after expansion; <= 3 notes on one step in any part but harmony | silent role or 4+ stack = error; harmony chord > 3 = warning, > 6 = error | same, warning fatal | A silent role means `every`/`from`/`until` emptied it; the skill says chords <= 3 notes, and 3+ stacked note-ons elsewhere are "dozens of rings". |
| density | notes per bar overall and per role; velocity spread; drum pitches (the deck maps 36/38/42,46/39); bass in MIDI 28-52; velocity < 30 | 4-120 notes/bar total, <= 32/bar for any role; the rest warnings | 6-80 and <= 20/bar | Reference rolls are 22-26 notes/bar. The bounds only catch the empty and the absurd, not taste. |

## Limitations found while building it

* Chord check is bar-granular: a chord that changes mid-bar is judged on its downbeat chord only, and a bass that plays the 5th or a 7th under a pad voiced differently is flagged. Bossa/jazz rolls (extended chords) fail it at 50-75 %.
* The key check treats the scale as the only legal notes; it knows nothing about modal mixture or leading tones (use `harmonic minor` as the key if you mean it).
* Structure is built on role counts, so a roll that builds with filter/density inside a constant set of roles passes only through the density or snare-roll signals.
* It does not look at rhythm quality, melodic shape, repetition, register clashes between parts, or the app's own limits beyond the schema.
