"""Unit tests for rollcheck (stdlib unittest). Run: python3 -m unittest -v test_rollcheck  (or `make test-rollcheck`)."""
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
import rollcheck as rc  # noqa: E402

# D minor, 140 BPM, 16 bars: Dm Bb F C one bar each, 4-bar sections.
CHORDS = [(38, [50, 53, 57]), (34, [46, 50, 53]), (41, [53, 57, 60]), (36, [48, 52, 55])]


def good():
    pad = [[i * 16, n, 16, 62] for i, (_, c) in enumerate(CHORDS) for n in c]
    bass = [[i * 16 + k, r, 2, 100] for i, (r, _) in enumerate(CHORDS) for k in (2, 6, 10, 14)]
    arp = [[i * 16 + k * 2, c[k % 3] + 12, 2, 70 + 10 * (k == 0)] for i, (_, c) in enumerate(CHORDS) for k in range(8)]
    return {
        "name": "T", "tempo": 140, "key": "D minor", "steps": 256, "parts": {
            "harmony": [{"every": 64, "until": 256, "notes": pad}],
            "arp": [{"every": 64, "until": 256, "notes": arp}],
            "kick": [{"from": 64, "every": 16, "until": 256, "notes": [[0], [4], [8], [12]]}],
            "hihat": [{"from": 64, "every": 16, "until": 256, "notes": [[2, 46, 2, 80], [6, 46, 2, 80], [10, 46, 2, 90], [14, 46, 2, 80]]}],
            "clap": [{"from": 128, "every": 16, "until": 256, "notes": [[4], [12]]}],
            "bass": [{"from": 128, "every": 64, "until": 256, "notes": bass}],
            "melody": [{"from": 192, "every": 64, "until": 256, "notes": [[0, 74, 6, 96], [8, 69, 4, 100], [16, 72, 6, 90]]}],
        }}


def run(req, **kw):
    return rc.analyse(req, **kw)


def errors(rep, check):
    return [i for i in rep["findings"] if i["check"] == check and i["severity"] == "error"]


class Good(unittest.TestCase):
    def test_passes_default_and_strict(self):
        for strict in (False, True):
            rep = run(good(), strict=strict)
            self.assertTrue(rep["pass"], rep["summary"])
            self.assertEqual(rep["score"], 1.0)
            self.assertEqual({c["status"] for c in rep["checks"].values()}, {"pass"})

    def test_accepts_saved_composition_wrapper(self):
        self.assertTrue(run({"kind": "compose", "request": good()})["pass"])


class Expansion(unittest.TestCase):
    def collect(self, req):
        f = rc.Findings()
        ev, steps = rc.expand(req, f)
        return ev, steps, f

    def test_every_from_until(self):
        req = {"steps": 64, "parts": {"kick": [{"from": 16, "every": 16, "until": 48, "notes": [[0], [8]]}]}}
        ev, steps, f = self.collect(req)
        self.assertEqual(sorted(e[1] for e in ev), [16, 24, 32, 40])
        self.assertEqual(steps, 64)
        self.assertEqual(f.items, [])

    def test_defaults_and_chord_spill(self):
        req = {"steps": 16, "parts": {"bass": [{"notes": [[0, 40]]}], "kick": [{"notes": [[0]]}]}}
        ev, _, _ = self.collect(req)
        bass = [e for e in ev if e[0] == "bass"][0]
        kick = [e for e in ev if e[0] == "kick"][0]
        self.assertEqual((bass[3], bass[4]), (2, 100))   # tonal default dur 2, vel 100
        self.assertEqual((kick[3], kick[2]), (1, None))  # drum default dur 1, no pitch

    def test_implicit_steps_round_up_to_bars(self):
        req = {"parts": {"kick": [{"until": 40, "every": 4, "notes": [[0]]}]}}
        _, steps, _ = self.collect(req)
        self.assertEqual(steps, 48)

    def test_single_segment_object_allowed(self):
        req = {"steps": 16, "parts": {"kick": {"notes": [[0]]}}}
        ev, _, f = self.collect(req)
        self.assertEqual(len(ev), 1)

    def test_every_clips_at_until(self):
        req = {"steps": 64, "parts": {"kick": [{"every": 16, "until": 40, "notes": [[0], [12]]}]}}
        ev, _, _ = self.collect(req)
        self.assertEqual(sorted(e[1] for e in ev), [0, 12, 16, 28, 32])


class SchemaFail(unittest.TestCase):
    def check(self, mutate, needle):
        r = good()
        mutate(r)
        rep = run(r)
        self.assertFalse(rep["pass"])
        self.assertEqual(rep["checks"]["schema"]["status"], "fail", rep["summary"])
        self.assertTrue(any(needle in i["message"] for i in errors(rep, "schema")), rep["findings"])

    def test_unknown_role(self):
        self.check(lambda r: r["parts"].update(cowbell=[{"notes": [[0]]}]), "unknown role")

    def test_bad_note_shape(self):
        self.check(lambda r: r["parts"]["bass"][0]["notes"].append([1]), "needs a midi")

    def test_five_fields(self):
        self.check(lambda r: r["parts"]["bass"][0]["notes"].append([1, 40, 2, 100, 5]), "must be [step")

    def test_velocity_out_of_range(self):
        self.check(lambda r: r["parts"]["bass"][0]["notes"].append([1, 40, 2, 200]), "vel")

    def test_steps_out_of_bounds(self):
        self.check(lambda r: r.update(steps=2048), "steps=")

    def test_until_past_steps(self):
        self.check(lambda r: r["parts"]["kick"][0].update(until=999), "until")

    def test_note_past_until_without_every(self):
        self.check(lambda r: r["parts"].update(snare=[{"from": 240, "until": 250, "notes": [[0, 38, 1, 90], [20, 38, 1, 90]]}]), "past until")

    def test_unknown_segment_key(self):
        self.check(lambda r: r["parts"]["kick"][0].update(repeat=4), "unknown key")

    def test_missing_tempo(self):
        self.check(lambda r: r.pop("tempo"), "tempo")

    def test_empty_parts(self):
        rep = run({"tempo": 120, "parts": {}})
        self.assertFalse(rep["pass"])

    def test_unknown_instrument_is_warning_then_fatal_in_strict(self):
        r = good()
        r["parts"]["bass"][0]["instrument"] = "kazoo"
        self.assertTrue(run(r)["pass"])
        self.assertFalse(run(r, strict=True)["pass"])


class KeyFail(unittest.TestCase):
    def test_out_of_key_reports_percent_and_notes(self):
        r = good()
        r["parts"]["arp"][0]["notes"] = [[s, 61 if s % 4 == 0 else 62, 2, 80] for s in range(0, 64, 2)]  # C# and D: half wrong
        rep = run(r)
        k = rep["checks"]["key"]
        self.assertEqual(k["status"], "fail")
        self.assertLess(k["in_key_pct"], 95)
        self.assertTrue(any(o["note"] == "C#5" or o["note"].startswith("C#") for o in k["offending"]))

    def test_few_out_of_key_notes_pass_default_fail_strict(self):
        r = good()
        r["parts"]["melody"][0]["notes"].append([20, 73, 2, 90])   # one C#
        r["parts"]["melody"][0]["every"] = 64
        self.assertEqual(run(r)["checks"]["key"]["status"], "pass")
        self.assertEqual(run(r, strict=True)["checks"]["key"]["status"], "fail")

    def test_key_override_and_modes(self):
        self.assertEqual(rc.scale_pcs("A minor"), rc.scale_pcs("C major"))
        self.assertEqual(rc.scale_pcs("Am"), rc.scale_pcs("a minor"))
        self.assertEqual(rc.scale_pcs("Bb major"), rc.scale_pcs("G min"))
        self.assertIsNone(rc.scale_pcs("purple"))
        rep = run(good(), key="C major")
        self.assertEqual(rep["checks"]["key"]["status"], "fail")

    def test_unparseable_key_is_skipped_but_strict_complains(self):
        r = good()
        r["key"] = "mellow"
        self.assertEqual(run(r)["checks"]["key"]["status"], "skipped")
        self.assertFalse(run(r, strict=True)["pass"])


class ChordFail(unittest.TestCase):
    def test_bass_off_chord(self):
        r = good()
        r["parts"]["bass"][0]["notes"] = [[i * 16 + k, 40, 2, 100] for i in range(4) for k in (2, 6, 10, 14)]  # E: in D minor, in none of the chords
        rep = run(r)
        c = rep["checks"]["chord"]
        self.assertEqual(c["status"], "fail")
        self.assertLess(c["agree_pct"], 85)
        self.assertTrue(c["mismatched_bars"])
        self.assertIn("bar", errors(rep, "chord")[0]["message"])

    def test_one_bad_bar_in_many_is_tolerated_by_default_not_strict(self):
        r = good()
        seg = r["parts"]["bass"][0]
        first = dict(seg, until=192, notes=[list(n) for n in seg["notes"]])
        first["notes"][0][1] = 40                      # E2: not in Dm; 1 bad bar of 8 evaluable = 87.5%
        r["parts"]["bass"] = [first, dict(seg, **{"from": 192})]
        rep = run(r)
        self.assertEqual(rep["checks"]["chord"]["status"], "pass")
        self.assertEqual(run(r, strict=True)["checks"]["chord"]["status"], "fail")

    def test_no_bass_skips(self):
        r = good()
        del r["parts"]["bass"]
        self.assertEqual(run(r)["checks"]["chord"]["status"], "skipped")


class StructureFail(unittest.TestCase):
    def test_drums_in_intro(self):
        r = good()
        r["parts"]["kick"][0]["from"] = 0
        r["parts"]["hihat"][0]["from"] = 0
        r["parts"]["clap"][0]["from"] = 0
        rep = run(r)
        self.assertEqual(rep["checks"]["structure"]["status"], "fail")
        self.assertTrue(any("intro" in i["message"] for i in errors(rep, "structure")))

    def test_flat_no_build(self):
        r = good()
        for role in ("kick", "hihat", "clap", "bass", "melody"):
            del r["parts"][role]
        rep = run(r)
        self.assertTrue(any("no build" in i["message"] for i in errors(rep, "structure")))

    def test_everything_at_once_has_no_build(self):
        r = good()
        r["parts"]["harmony"][0]["from"] = 64
        r["parts"]["arp"][0]["from"] = 64
        for role in ("clap", "bass", "melody"):
            r["parts"][role][0]["from"] = 64
        rep = run(r)
        self.assertEqual(rep["checks"]["structure"]["status"], "fail")

    def test_short_loop_is_skipped(self):
        r = {"tempo": 120, "key": "A minor", "steps": 64, "parts": {"kick": [{"every": 16, "notes": [[0]]}], "bass": [{"every": 16, "notes": [[2, 45]]}]}}
        self.assertEqual(run(r)["checks"]["structure"]["status"], "skipped")


class RolesFail(unittest.TestCase):
    def test_declared_role_silent(self):
        r = good()
        r["parts"]["clap"][0]["from"] = 255      # first hit past until (the every loop never lands)
        r["parts"]["clap"][0]["until"] = 255
        rep = run(r)
        self.assertFalse(rep["pass"])
        self.assertIn("clap", rep["checks"]["roles"]["silent"] + [i["message"].split()[0] for i in rep["findings"]])

    def test_empty_by_every_window(self):
        r = good()
        r["parts"]["clap"] = [{"from": 100, "until": 100 + 1, "every": 16, "notes": [[8]]}]   # note lands at 108 >= until
        rep = run(r)
        self.assertIn("clap", rep["checks"]["roles"]["silent"])
        self.assertEqual(rep["checks"]["roles"]["status"], "fail")

    def test_four_notes_on_a_step_outside_harmony(self):
        r = good()
        r["parts"]["arp"][0]["notes"] += [[0, 62, 2, 80], [0, 65, 2, 80], [0, 69, 2, 80]]   # already one at step 0
        rep = run(r)
        self.assertEqual(rep["checks"]["roles"]["status"], "fail")
        self.assertIn("more than 3", errors(rep, "roles")[0]["message"])

    def test_harmony_chord_of_four_is_only_a_warning(self):
        r = good()
        r["parts"]["harmony"][0]["notes"].append([0, 60, 16, 62])
        rep = run(r)
        self.assertEqual(rep["checks"]["roles"]["status"], "pass")
        self.assertTrue(any(i["severity"] == "warn" and i["check"] == "roles" for i in rep["findings"]))


class DensityFail(unittest.TestCase):
    def test_too_sparse(self):
        r = {"tempo": 120, "key": "A minor", "steps": 256, "parts": {"kick": [{"notes": [[0]]}], "bass": [{"notes": [[2, 45]]}]}}
        rep = run(r)
        self.assertEqual(rep["checks"]["density"]["status"], "fail")

    def test_part_too_busy(self):
        r = good()
        r["parts"]["hihat"] = [{"every": 16, "until": 256, "notes": [[s, 42, 1, 70 + i] for s in range(16)]} for i in range(3)]
        rep = run(r)
        self.assertTrue(any("hihat plays" in i["message"] for i in errors(rep, "density")))

    def test_flat_velocity_is_warning_fatal_in_strict(self):
        r = good()
        for p in r["parts"].values():
            for s in p:
                s["notes"] = [n[:3] + [100] if len(n) > 1 else n for n in s["notes"]]
        rep = run(r)
        self.assertTrue(rep["pass"], rep["summary"])
        self.assertTrue(any("distinct velocities" in i["message"] for i in rep["findings"]))
        self.assertFalse(run(r, strict=True)["pass"])


class Cli(unittest.TestCase):
    def call(self, *args, stdin=None):
        p = subprocess.run([sys.executable, os.path.join(HERE, "rollcheck.py"), *args], input=stdin, capture_output=True, text=True)
        return p

    def test_exit_codes(self):
        with tempfile.TemporaryDirectory() as d:
            g = os.path.join(d, "g.json")
            b = os.path.join(d, "b.json")
            with open(g, "w") as fh:
                json.dump(good(), fh)
            bad = good()
            bad["parts"]["bass"][0]["notes"] = [[i * 16 + k, 40, 2, 100] for i in range(4) for k in (2, 6, 10, 14)]
            with open(b, "w") as fh:
                json.dump(bad, fh)
            p = self.call(g)
            self.assertEqual(p.returncode, 0)
            self.assertTrue(json.loads(p.stdout)["pass"])
            p = self.call(b)
            self.assertEqual(p.returncode, 1)
            self.assertFalse(json.loads(p.stdout)["pass"])
            self.assertEqual(self.call(os.path.join(d, "nope.json")).returncode, 2)
            self.assertEqual(self.call(g, "--skip", "schema").returncode, 2)
            self.assertEqual(self.call(b, "--skip", "chord").returncode, 0)
            self.assertEqual(self.call(g, b).returncode, 1)
            self.assertEqual(self.call(b, "--set", "chord_pct=0").returncode, 0)
            self.assertEqual(self.call(g, "--set", "bogus=1").returncode, 2)

    def test_stdin_and_garbage(self):
        p = self.call("-", stdin=json.dumps(good()))
        self.assertEqual(p.returncode, 0)
        self.assertEqual(self.call("-", stdin="{not json").returncode, 2)

    def test_non_object_json(self):
        p = self.call("-", stdin="[1,2]")
        self.assertEqual(p.returncode, 1)


class Examples(unittest.TestCase):
    def load(self, rel):
        with open(os.path.join(ROOT, rel)) as fh:
            return json.load(fh)

    def test_channel_producer_example_passes_strict(self):
        rep = run(self.load(".claude/skills/channel-producer/example.json"), strict=True)
        self.assertTrue(rep["pass"], rep["summary"])

    def test_channel_producer_example_is_load_false_with_pool(self):
        r = self.load(".claude/skills/channel-producer/example.json")
        self.assertIs(r["load"], False)
        self.assertTrue(r.get("set"))

    def test_dj_compose_example_is_schema_valid(self):
        rep = run(self.load(".claude/skills/dj-compose/example.json"))
        self.assertEqual(rep["checks"]["schema"]["status"], "pass", rep["findings"])


if __name__ == "__main__":
    unittest.main()
