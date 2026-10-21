#!/usr/bin/env python3
"""rollcheck: score a dj_compose / dj_inspired request WITHOUT audio.

    rollcheck.py REQUEST.json [MORE.json ...] [--strict] [--key "A minor"] [--skip chord,structure] [--quiet]
    rollcheck.py -            # request on stdin

Reads the request (the `parts` dict with segments {from, every, until, instrument, notes}, plus tempo / key /
steps) or a saved composition file (its `request` field). Prints a JSON report on stdout and exits 0 when every
check passes, 1 when any fails, 2 on a usage or unreadable-input problem.

What it can tell you: structural and music-theory mistakes (bad shapes, notes outside the key, a bass that
disagrees with the chord, no build, silent roles). What it cannot tell you: whether the roll sounds good.
Passing is a filter, not a verdict. See README.md for the thresholds and their reasons.

Dependency-free Python 3.8+. Reuses and adapts the scoring code in llm-harness/trackgen/score.py.
"""
import argparse
import json
import math
import re
import sys

DRUMS = ["kick", "snare", "hihat", "clap"]
PITCHED = ["bass", "melody", "harmony", "arp"]
ROLES = DRUMS + PITCHED
SEG_KEYS = {"instrument", "every", "from", "until", "notes"}
MAX_STEPS = 1024
STEPS_PER_BAR = 16
# Beats instrument names, from .claude/skills/dj-compose/SKILL.md section 4. An unknown name is a warning:
# the list can lag the app, and a typo is cheap to fix from the finding.
INSTRUMENTS = set("""drums drums-808 drums-v8 drums-lofi drums-cr78 drums-breakbeat
bass sub-bass acid reese fm-bass drop-bass 808-bass rubber-bass duo-bass wobble-bass
lead square-lead pwm-lead sync-lead supersaw detuned-saw trance-lead big-saw hoover scream-lead screech
wobble-lead tape-lead chiptune distorted-lead duo-lead
piano electric-piano organ rave-organ harpsichord clavinet marimba vibes kalimba music-box fm-bell am-bell
pluck bright-pluck muted-pluck edm-pluck edm-stab rave-stab
warm-pad dark-pad glass-pad am-pad pad strings choir brass sax trumpet flute acoustic-guitar electric-guitar
distorted-guitar sitar steel-drum laser talkbox""".split())
DRUM_NOTES = {"kick": {36}, "snare": {38}, "hihat": {42, 46}, "clap": {39}}
BASS_RANGE = (28, 52)

# threshold sets: default / strict. Reasons are in README.md.
LIMITS = {
    False: dict(inkey_pct=95.0, chord_pct=85.0, intro_drum_hits_per_bar=8.0, intro_drum_roles=2,
                min_rise=2, min_events_per_bar=4.0, max_events_per_bar=120.0, max_part_events_per_bar=32.0,
                warnings_fail=False),
    True: dict(inkey_pct=100.0, chord_pct=95.0, intro_drum_hits_per_bar=0.0, intro_drum_roles=0,
               min_rise=2, min_events_per_bar=6.0, max_events_per_bar=80.0, max_part_events_per_bar=20.0,
               warnings_fail=True),
}

NAT = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
MODES = {
    "major": [0, 2, 4, 5, 7, 9, 11], "ionian": [0, 2, 4, 5, 7, 9, 11],
    "minor": [0, 2, 3, 5, 7, 8, 10], "aeolian": [0, 2, 3, 5, 7, 8, 10],
    "dorian": [0, 2, 3, 5, 7, 9, 10], "phrygian": [0, 1, 3, 5, 7, 8, 10], "lydian": [0, 2, 4, 6, 7, 9, 11],
    "mixolydian": [0, 2, 4, 5, 7, 9, 10], "locrian": [0, 1, 3, 5, 6, 8, 10],
    "harmonic minor": [0, 2, 3, 5, 7, 8, 11], "melodic minor": [0, 2, 3, 5, 7, 9, 11],
}
NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def scale_pcs(key):
    """'A minor' / 'F# dorian' / 'Bb major' / 'Am' -> set of pitch classes, or None when unparseable."""
    if not isinstance(key, str):
        return None
    m = re.match(r"^\s*([A-Ga-g])([#b♯♭]?)\s*(.*?)\s*$", key)
    if not m:
        return None
    root = NAT[m.group(1).upper()] + {"#": 1, "♯": 1, "b": -1, "♭": -1, "": 0}[m.group(2)]
    rest = m.group(3).lower().replace("-", " ")
    if rest in ("", "m", "min"):
        rest = "major" if rest == "" else "minor"
    if rest in ("maj", "major"):
        rest = "major"
    if rest.startswith("min") and rest not in MODES:
        rest = "minor"
    if rest not in MODES:
        return None
    return {(root + i) % 12 for i in MODES[rest]}


def pc_name(midi):
    return f"{NAMES[midi % 12]}{midi // 12 - 1}"


def _isint(x):
    return isinstance(x, int) and not isinstance(x, bool)


class Findings:
    def __init__(self):
        self.items = []

    def add(self, check, severity, message):
        self.items.append({"check": check, "severity": severity, "message": message})

    def error(self, check, message):
        self.add(check, "error", message)

    def warn(self, check, message):
        self.add(check, "warn", message)


def expand(req, f):
    """-> (events, steps). events: (role, abs_step, midi|None, dur, vel, instrument, segment_label)."""
    ev = []
    parts = req.get("parts")
    if not isinstance(parts, dict) or not parts:
        f.error("schema", "parts is missing, empty or not an object")
        return ev, None
    steps = req.get("steps")
    if steps is not None and (not _isint(steps) or not 1 <= steps <= MAX_STEPS):
        f.error("schema", f"steps={steps!r} must be an integer 1..{MAX_STEPS}")
        steps = None
    explicit_steps = steps is not None
    # implicit length: the furthest end any segment states, to whole bars
    if steps is None:
        end = 0
        for p in parts.values():
            for s in (p if isinstance(p, list) else [p]):
                if not isinstance(s, dict) or not isinstance(s.get("notes"), list):
                    continue
                un = s.get("until")
                if _isint(un):
                    end = max(end, un)
                    continue
                fr = s.get("from", 0) if _isint(s.get("from", 0)) else 0
                ext = 0
                for n in s["notes"]:
                    if isinstance(n, list) and n and all(_isint(x) for x in n):
                        ext = max(ext, n[0] + (n[2] if len(n) > 2 else 1))
                end = max(end, fr + ext)
        steps = min(MAX_STEPS, max(STEPS_PER_BAR, int(math.ceil(end / STEPS_PER_BAR)) * STEPS_PER_BAR))
    elif steps % STEPS_PER_BAR:
        f.warn("schema", f"steps={steps} is not a whole number of bars (multiples of {STEPS_PER_BAR})")
    for role, p in parts.items():
        if role not in ROLES:
            f.error("schema", f"unknown role {role!r} (roles: {', '.join(ROLES)})")
            continue
        segs = p if isinstance(p, list) else [p]
        if not segs:
            f.error("schema", f"{role}: empty segment list")
        for si, s in enumerate(segs):
            lab = f"{role}[{si}]"
            if not isinstance(s, dict):
                f.error("schema", f"{lab}: segment is not an object")
                continue
            for k in s:
                if k not in SEG_KEYS:
                    f.error("schema", f"{lab}: unknown key {k!r} (allowed: {', '.join(sorted(SEG_KEYS))})")
            ins = s.get("instrument")
            if ins is not None and ins not in INSTRUMENTS:
                f.warn("schema", f"{lab}: instrument {ins!r} is not in the dj-compose skill's list")
            fr, un, every = s.get("from", 0), s.get("until", steps), s.get("every")
            bad = False
            for nm, v in (("from", fr), ("until", un)):
                if not _isint(v) or v < 0 or v > steps:
                    f.error("schema", f"{lab}: {nm}={v!r} is outside 0..{steps}")
                    bad = True
            if bad:
                continue
            if fr >= un:
                f.error("schema", f"{lab}: from={fr} is not before until={un}")
                continue
            if every is not None and (not _isint(every) or every <= 0):
                f.error("schema", f"{lab}: every={every!r} must be a positive integer")
                every = None
            if every is not None and "until" not in s and not explicit_steps:
                f.warn("schema", f"{lab}: every without until or steps repeats only to the roll's implied end ({steps})")
            notes = s.get("notes")
            if not isinstance(notes, list) or not notes:
                f.error("schema", f"{lab}: notes missing or empty")
                continue
            pat = []
            for ni, n in enumerate(notes):
                nl = f"{lab}.notes[{ni}]"
                if not isinstance(n, list) or not 1 <= len(n) <= 4:
                    f.error("schema", f"{nl}: must be [step, midi, dur?, vel?], got {n!r}")
                    continue
                if not all(_isint(x) for x in n):
                    f.error("schema", f"{nl}: all four fields are integers, got {n!r}")
                    continue
                st = n[0]
                midi = n[1] if len(n) > 1 else None
                dur = n[2] if len(n) > 2 else (2 if role in PITCHED else 1)
                vel = n[3] if len(n) > 3 else 100
                if role in PITCHED and midi is None:
                    f.error("schema", f"{nl}: pitched role {role} needs a midi pitch, got {n!r}")
                    continue
                if midi is not None and not 0 <= midi <= 127:
                    f.error("schema", f"{nl}: midi {midi} outside 0..127")
                    continue
                if dur < 1:
                    f.error("schema", f"{nl}: dur {dur} < 1")
                    continue
                if not 1 <= vel <= 127:
                    f.error("schema", f"{nl}: vel {vel} outside 1..127")
                    continue
                if st < 0:
                    f.error("schema", f"{nl}: negative step {st}")
                    continue
                if every is not None and st >= every:
                    f.warn("schema", f"{nl}: step {st} is past the pattern length every={every}; it lands in the next repeat")
                pat.append((st, midi, dur, vel))
            starts = range(fr, un, every) if every else [fr]
            for r in starts:
                for st, midi, dur, vel in pat:
                    t = r + st
                    if t >= un:
                        if not every:
                            f.error("schema", f"{lab}: note at absolute step {t} is at or past until={un}")
                        continue
                    ev.append((role, t, midi, dur, vel, ins, lab))
    return ev, steps


# ---------------------------------------------------------------- checks

def check_schema_top(req, f, key_override):
    tempo = req.get("tempo")
    if not isinstance(tempo, (int, float)) or isinstance(tempo, bool) or not 30 <= tempo <= 300:
        f.error("schema", f"tempo={tempo!r} must be a number 30..300")
    sw = req.get("swing")
    if sw is not None and (not isinstance(sw, (int, float)) or isinstance(sw, bool) or not 0 <= sw <= 100):
        f.error("schema", f"swing={sw!r} must be 0..100")
    if req.get("load") not in (None, True, False):
        f.error("schema", f"load={req.get('load')!r} must be true or false")


def check_key(ev, key, f, lim):
    r = {"key": key}
    sc = scale_pcs(key)
    if sc is None:
        msg = "no key stated" if key in (None, "") else f"key {key!r} not understood (try 'A minor', 'F# dorian')"
        f.warn("key", msg + "; in-key check skipped")
        r.update(skipped=True)
        return r
    pit = [e for e in ev if e[0] in PITCHED]
    if not pit:
        r.update(skipped=True)
        return r
    out = [e for e in pit if e[2] % 12 not in sc]
    pct = 100.0 * (len(pit) - len(out)) / len(pit)
    cnt = {}
    for e in out:
        cnt[(e[0], pc_name(e[2]))] = cnt.get((e[0], pc_name(e[2])), 0) + 1
    off = [{"role": k[0], "note": k[1], "count": v} for k, v in sorted(cnt.items(), key=lambda kv: -kv[1])[:12]]
    r.update(pitched_notes=len(pit), out_of_key=len(out), in_key_pct=round(pct, 1), offending=off,
             scale=[NAMES[p] for p in sorted(sc)])
    if pct < lim["inkey_pct"]:
        f.error("key", f"{pct:.1f}% of pitched notes in {key} (need {lim['inkey_pct']:g}%); "
                       f"out of key: " + ", ".join(f"{o['role']} {o['note']} x{o['count']}" for o in off[:8]))
    elif out:
        f.warn("key", f"{len(out)} pitched notes outside {key}: " + ", ".join(f"{o['role']} {o['note']} x{o['count']}" for o in off[:6]))
    return r


def _sounding(ev, role, t):
    return [e for e in ev if e[0] == role and e[1] <= t < e[1] + e[3]]


def check_chord(ev, bars, f, lim):
    r = {}
    bass_ev = sorted((e for e in ev if e[0] == "bass"), key=lambda e: e[1])
    har = [e for e in ev if e[0] == "harmony"]
    if not bass_ev or not har:
        r.update(skipped=True, reason="needs both bass and harmony")
        return r
    evaluable = agree = 0
    bad = []
    for b in range(bars):
        t = b * STEPS_PER_BAR
        chord = {e[2] % 12 for e in har if e[1] <= t < e[1] + e[3]}
        if not chord:
            chord = {e[2] % 12 for e in har if t <= e[1] < t + STEPS_PER_BAR}
        sb = [e for e in bass_ev if e[1] <= t < e[1] + e[3]]
        if not sb:
            sb = [e for e in bass_ev if t <= e[1] < t + STEPS_PER_BAR][:1]
        if not chord or not sb:
            continue
        evaluable += 1
        pc = min(sb, key=lambda e: e[2])[2] % 12  # the lowest sounding bass note is the root candidate
        if pc in chord:
            agree += 1
        else:
            bad.append({"bar": b + 1, "bass": NAMES[pc], "chord": [NAMES[p] for p in sorted(chord)]})
    if not evaluable:
        r.update(skipped=True, reason="no bar has both a bass note and a harmony chord")
        f.warn("chord", "no bar has both bass and harmony; chord check skipped")
        return r
    pct = 100.0 * agree / evaluable
    r.update(bars_evaluable=evaluable, bars_agree=agree, agree_pct=round(pct, 1), mismatched_bars=bad[:12])
    if pct < lim["chord_pct"]:
        f.error("chord", f"bass root is in the chord on {agree}/{evaluable} bars ({pct:.0f}%, need {lim['chord_pct']:g}%): "
                + "; ".join(f"bar {x['bar']} bass {x['bass']} vs {'/'.join(x['chord'])}" for x in bad[:6]))
    elif bad:
        f.warn("chord", f"bass off the chord on {len(bad)} bar(s): " + "; ".join(f"bar {x['bar']} bass {x['bass']} vs {'/'.join(x['chord'])}" for x in bad[:4]))
    return r


def bar_stats(ev, bars):
    roles = [set() for _ in range(bars)]
    notes = [0] * bars
    snares = [0] * bars
    drum_hits = [0] * bars
    drum_roles = [set() for _ in range(bars)]
    for e in ev:
        s, last = e[1] // STEPS_PER_BAR, min(bars - 1, (e[1] + max(e[3], 1) - 1) // STEPS_PER_BAR)
        for b in range(s, last + 1):
            if b < bars:
                roles[b].add(e[0])
        b0 = e[1] // STEPS_PER_BAR
        if b0 < bars:
            notes[b0] += 1
            if e[0] == "snare":
                snares[b0] += 1
            if e[0] in DRUMS:
                drum_hits[b0] += 1
                drum_roles[b0].add(e[0])
    return roles, notes, snares, drum_hits, drum_roles


def _mean(xs):
    xs = list(xs)
    return sum(xs) / len(xs) if xs else 0.0


def check_structure(ev, bars, f, lim):
    r = {"bars": bars}
    if bars < 8:
        r.update(skipped=True, reason="under 8 bars: a loop, no intro/drop to judge")
        return r
    roles, notes, snares, hits, droles = bar_stats(ev, bars)
    cnt = [len(s) for s in roles]
    r["roles_per_bar"] = cnt
    intro = min(4, max(1, bars // 4))
    # (1) drums absent or sparse in the intro
    ih = _mean(hits[:intro])
    ir = len(set().union(*droles[:intro]))
    r.update(intro_bars=intro, intro_drum_hits_per_bar=round(ih, 1), intro_drum_roles=ir)
    if ih > lim["intro_drum_hits_per_bar"] or ir > lim["intro_drum_roles"]:
        f.error("structure", f"intro (bars 1-{intro}) has {ih:.1f} drum hits/bar across {ir} drum role(s); "
                f"want at most {lim['intro_drum_hits_per_bar']:g} hits/bar and {lim['intro_drum_roles']} drum role(s): "
                "hold the drums back until the build")
    # (2) the first drop: the first bar after the intro whose role count reaches 3/4 of the peak
    peak = max(cnt)
    rise = peak - cnt[0]
    if rise < lim["min_rise"]:
        f.error("structure", f"no build: role count goes {cnt[0]} -> peak {peak}; add at least {lim['min_rise']} roles over the form")
        r.update(drop_bar=None)
        return r
    thr = max(math.ceil(0.75 * peak), cnt[0] + lim["min_rise"])
    D = next((b for b in range(intro, bars) if cnt[b] >= thr), None)
    if D is None:
        D = next(b for b in range(bars) if cnt[b] == peak)
    r["drop_bar"] = D + 1
    r["drop_roles"] = cnt[D]
    # (3) a build before it: role count up from the opening, or note density up, or a snare roll
    pre_roll = (snares[D - 2] + snares[D - 1]) if D >= 2 else 0
    dens_now = _mean(notes[max(0, D - 2):D])
    dens_before = _mean(notes[max(0, D - 6):max(0, D - 2)]) if D > 2 else 0.0
    roles_up = D >= 1 and cnt[D - 1] > cnt[0]
    dens_up = D > 2 and dens_now > dens_before
    r.update(build_roles_up=roles_up, build_density_up=dens_up, snare_roll_notes=pre_roll)
    if not (roles_up or dens_up or pre_roll >= 8):
        f.error("structure", f"no build before the first drop (bar {D + 1}): the bars before it have no more roles or notes than the intro "
                "and no snare roll; stage the entrances (hats, then bass, then clap) and roll the snare in the last bar")
    # (4) more roles after the drop than before it
    before = _mean(cnt[max(0, D - 4):D])
    after = _mean(cnt[D:D + 4])
    r.update(roles_before_drop=round(before, 2), roles_after_drop=round(after, 2))
    if not after > before:
        f.error("structure", f"drop at bar {D + 1} has no more active roles than the bars before it ({after:.1f} vs {before:.1f})")
    return r


def check_roles(req, ev, f):
    r = {}
    parts = req.get("parts") if isinstance(req.get("parts"), dict) else {}
    declared = [k for k in parts if k in ROLES]
    got = {e[0] for e in ev}
    silent = [k for k in declared if k not in got]
    r.update(declared=declared, sounding=sorted(got), silent=silent)
    for k in silent:
        f.error("roles", f"{k} is declared but produces no notes (every/from/until leave it empty?)")
    stack = {}
    for e in ev:
        stack[(e[0], e[1])] = stack.get((e[0], e[1]), 0) + 1
    over = sorted(((k, v) for k, v in stack.items() if v > 3 and k[0] != "harmony"), key=lambda kv: kv[0][1])
    r["max_stack_non_harmony"] = max([v for k, v in stack.items() if k[0] != "harmony"], default=0)
    r["max_stack_harmony"] = max([v for k, v in stack.items() if k[0] == "harmony"], default=0)
    if over:
        f.error("roles", f"{len(over)} step(s) with more than 3 simultaneous notes outside harmony, e.g. {over[0][0][0]} at step "
                f"{over[0][0][1]} has {over[0][1]}")
    hv = sorted(((k, v) for k, v in stack.items() if k[0] == "harmony" and v > 3), key=lambda kv: kv[0][1])
    if hv:
        sev = f.error if hv[0][1] > 6 else f.warn
        sev("roles", f"harmony chord of {hv[0][1]} notes at step {hv[0][0][1]} (keep chords to 3)")
    return r


def check_density(ev, bars, f, lim):
    r = {}
    if not ev:
        r.update(skipped=True)
        return r
    epb = len(ev) / bars
    r["events_per_bar"] = round(epb, 1)
    vels = [e[4] for e in ev]
    r.update(vel_min=min(vels), vel_max=max(vels), vel_distinct=len(set(vels)))
    if epb < lim["min_events_per_bar"]:
        f.error("density", f"only {epb:.1f} notes per bar overall (min {lim['min_events_per_bar']:g}): too sparse to be a track")
    if epb > lim["max_events_per_bar"]:
        f.error("density", f"{epb:.1f} notes per bar overall (max {lim['max_events_per_bar']:g}): too dense")
    per = {}
    for e in ev:
        per[e[0]] = per.get(e[0], 0) + 1
    busy = {k: round(v / bars, 1) for k, v in per.items() if v / bars > lim["max_part_events_per_bar"]}
    r["events_per_bar_by_role"] = {k: round(v / bars, 1) for k, v in sorted(per.items())}
    for k, v in busy.items():
        f.error("density", f"{k} plays {v} notes per bar on average (max {lim['max_part_events_per_bar']:g})")
    if len(set(vels)) < 3:
        f.warn("density", f"only {len(set(vels))} distinct velocities in the whole roll; vary them (accents, 55-75 pads, 95-125 drums)")
    if max(vels) < 80:
        f.warn("density", f"loudest velocity is {max(vels)}; the mix will be quiet")
    for role in DRUMS:
        d = [e for e in ev if e[0] == role and e[2] is not None and e[2] not in DRUM_NOTES[role]]
        if d:
            f.warn("density", f"{role} uses midi {sorted({e[2] for e in d})} (the deck maps {sorted(DRUM_NOTES[role])}); omit the pitch")
    bass_out = [e for e in ev if e[0] == "bass" and not BASS_RANGE[0] <= e[2] <= BASS_RANGE[1]]
    if bass_out:
        f.warn("density", f"{len(bass_out)} bass notes outside MIDI {BASS_RANGE[0]}-{BASS_RANGE[1]} (e.g. {sorted({e[2] for e in bass_out})[:4]})")
    if any(e[4] < 30 for e in ev if e[0] in PITCHED):
        f.warn("density", "some pitched notes have velocity under 30 and will be inaudible")
    return r


CHECKS = ["schema", "key", "chord", "structure", "roles", "density"]


def analyse(req, strict=False, key=None, skip=(), overrides=None):
    lim = dict(LIMITS[bool(strict)])
    lim.update(overrides or {})
    f = Findings()
    if not isinstance(req, dict):
        f.error("schema", "request is not a JSON object")
        return _report(req, f, {}, [], lim, strict, None, skip)
    if isinstance(req.get("request"), dict) and "parts" not in req:   # a saved composition wraps the request
        req = req["request"]
    check_schema_top(req, f, key)
    ev, steps = expand(req, f)
    key = key if key is not None else req.get("key")
    bars = (steps or 0) // STEPS_PER_BAR
    res = {}
    res["schema"] = {"events": len(ev), "steps": steps, "bars": bars, "tempo": req.get("tempo")}
    if not ev:
        f.error("schema", "the roll has no notes after expansion")
    else:
        res["key"] = check_key(ev, key, f, lim)
        res["chord"] = check_chord(ev, bars, f, lim)
        res["structure"] = check_structure(ev, bars, f, lim)
        res["roles"] = check_roles(req, ev, f)
        res["density"] = check_density(ev, bars, f, lim)
    if strict and key in (None, ""):
        f.error("key", "strict mode requires a key")
    return _report(req, f, res, ev, lim, strict, key, skip)


def _report(req, f, res, ev, lim, strict, key, skip):
    skip = set(skip)
    items = [i for i in f.items if i["check"] not in skip]
    if lim["warnings_fail"]:
        for i in items:
            if i["severity"] == "warn":
                i["severity"] = "error"
                i["message"] += " (warning, fatal in --strict)"
    checks = {}
    for name in CHECKS:
        sub = dict(res.get(name, {}))
        errs = [i for i in items if i["check"] == name and i["severity"] == "error"]
        if name in skip:
            sub["status"] = "skipped (--skip)"
        elif errs:
            sub["status"] = "fail"
        elif sub.get("skipped"):
            sub["status"] = "skipped"
        elif name not in res and name != "schema":
            sub["status"] = "not run"
        else:
            sub["status"] = "pass"
        checks[name] = sub
    ran = [c for c in checks.values() if c["status"] in ("pass", "fail")]
    passed = [c for c in ran if c["status"] == "pass"]
    ok = bool(ran) and len(passed) == len(ran)
    return {
        "pass": ok,
        "strict": bool(strict),
        "score": round(len(passed) / len(ran), 2) if ran else 0.0,
        "name": req.get("name") if isinstance(req, dict) else None,
        "tempo": req.get("tempo") if isinstance(req, dict) else None,
        "key": key,
        "checks": checks,
        "findings": items,
        "summary": ("pass" if ok else "FAIL: " + "; ".join(i["message"] for i in items if i["severity"] == "error")[:600]),
        "note": "A pass means no structural or music-theory mistake was found. It says nothing about whether the roll sounds good.",
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="Score a dj_compose/dj_inspired request without audio.")
    ap.add_argument("files", nargs="+", help="request JSON (or a saved composition), or - for stdin")
    ap.add_argument("--strict", action="store_true", help="tighter thresholds; warnings fail")
    ap.add_argument("--key", help="override/supply the key, e.g. 'A minor' (the channel's pinned key)")
    ap.add_argument("--skip", default="", help="comma list of checks to skip: " + ",".join(CHECKS[1:]))
    ap.add_argument("--set", action="append", default=[], metavar="NAME=VALUE",
                    help="override a threshold, e.g. inkey_pct=90 (names: " + ", ".join(sorted(k for k in LIMITS[False] if k != "warnings_fail")) + ")")
    ap.add_argument("--quiet", action="store_true", help="print only pass/fail summary lines")
    a = ap.parse_args(argv)
    skip = [s for s in a.skip.split(",") if s]
    for s in skip:
        if s not in CHECKS[1:]:
            print(f"rollcheck: cannot skip {s!r}", file=sys.stderr)
            return 2
    over = {}
    for kv in a.set:
        k, _, v = kv.partition("=")
        try:
            if k not in LIMITS[False] or k == "warnings_fail":
                raise ValueError
            over[k] = float(v)
        except ValueError:
            print(f"rollcheck: bad --set {kv!r}", file=sys.stderr)
            return 2
    reports = []
    for fn in a.files:
        try:
            req = json.load(sys.stdin) if fn == "-" else json.load(open(fn))
        except (OSError, ValueError) as e:
            print(f"rollcheck: cannot read {fn}: {e}", file=sys.stderr)
            return 2
        rep = analyse(req, strict=a.strict, key=a.key, skip=skip, overrides=over)
        rep["file"] = fn
        reports.append(rep)
    if a.quiet:
        for r in reports:
            print(("PASS " if r["pass"] else "FAIL ") + r["file"] + ("" if r["pass"] else "  " + r["summary"]))
    else:
        out = reports[0] if len(reports) == 1 else {"pass": all(r["pass"] for r in reports), "reports": reports}
        print(json.dumps(out, indent=2))
    return 0 if all(r["pass"] for r in reports) else 1


if __name__ == "__main__":
    sys.exit(main())
