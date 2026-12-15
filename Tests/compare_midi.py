#!/usr/bin/env python3
"""Compare reference A, baseline B and reference-influenced C (same 4/4 passage).

Exit 0: all checks pass. Exit 1: validation failed. Metrics are printed as JSON either way.
Self-check: compare_midi.py --self-test
"""
import argparse
import json
import sys

import mido

PPQ = 960
TOL = 25  # ticks at PPQ 960
BASS_BELOW = 48  # MIDI notes below C3


def analyze(mid):
    scale = PPQ / mid.ticks_per_beat
    errors, notes, cc64 = [], [], []
    tempos, sigs = [], []
    held, sustain = {}, {}  # (ch, pitch) -> (start, velocity); ch -> down?
    end = tick = 0
    if mid.type == 2:
        errors.append("type 2 (asynchronous) MIDI is not supported")
    for msg in mido.merge_tracks(mid.tracks):
        tick += msg.time
        t = round(tick * scale)
        end = max(end, t)
        if msg.type == "set_tempo":
            tempos.append((t, msg.tempo))
        elif msg.type == "time_signature":
            sigs.append((t, msg.numerator, msg.denominator))
        elif msg.type == "control_change" and msg.control == 64:
            cc64.append((t, msg.channel, msg.value))
            sustain[msg.channel] = msg.value >= 64
        elif msg.type in ("note_on", "note_off"):
            key = (msg.channel, msg.note)
            where = f"ch{msg.channel + 1} note {msg.note} tick {t}"
            if msg.type == "note_on" and msg.velocity > 0:
                if key in held:
                    errors.append(f"overlapping note: {where}")
                held[key] = (t, msg.velocity)
            elif key not in held:
                errors.append(f"note-off without note-on: {where}")
            else:
                start, vel = held.pop(key)
                if t <= start:
                    errors.append(f"zero-length note: {where}")
                notes.append((start, t, msg.channel, msg.note, vel))
    errors += [f"missing note-off: ch{c + 1} note {p} tick {s}" for (c, p), (s, _) in held.items()]
    errors += [f"sustain down at end: ch{c + 1}" for c, down in sustain.items() if down]
    if any(n != 4 or d != 4 for _, n, d in sigs):
        errors.append("time signature is not 4/4")
    return {
        "errors": errors,
        "notes": sorted(notes),
        "cc64": cc64,
        "length": end,
        "tempo_map": tempo_map(tempos),
    }


def tempo_map(events):
    """Effective tempo changes only; MIDI default is 500000 us/beat."""
    at = {0: 500000}
    at.update(events)  # last event on a tick wins
    out = []
    for t, tempo in sorted(at.items()):
        if not out or out[-1][1] != tempo:
            out.append((t, tempo))
    return out


def matches(a, b):
    """Max one-to-one onset pairs within TOL (two-pointer over sorted lists)."""
    i = j = n = 0
    while i < len(a) and j < len(b):
        if abs(a[i] - b[j]) <= TOL:
            n, i, j = n + 1, i + 1, j + 1
        elif a[i] < b[j]:
            i += 1
        else:
            j += 1
    return n


def onsets(d):
    return sorted({n[0] for n in d["notes"]})


def timing(x, y):
    """F1 of unique onset positions: 1.0 = every onset has a partner, 0.0 = none."""
    a, b = onsets(x), onsets(y)
    m = matches(a, b)
    return {
        "matched": m,
        "precision": round(m / len(b), 4) if b else None,  # share of y found in x
        "recall": round(m / len(a), 4) if a else None,  # share of x found in y
        "f1": round(2 * m / (len(a) + len(b)), 4) if a or b else None,
    }


def mean(values):
    return round(sum(values) / len(values), 2) if values else None


def metrics(d):
    notes = d["notes"]
    bass = [n[3] for n in notes if n[3] < BASS_BELOW]
    return {
        "note_count": len(notes),
        "unique_onsets": len(onsets(d)),
        "mean_velocity": mean([n[4] for n in notes]),
        "bass": {
            "count_below_48": len(bass),
            "share": round(len(bass) / len(notes), 4) if notes else None,
            "lowest": min((n[3] for n in notes), default=None),
            "mean_pitch": mean(bass),
        },
        "cc64": {
            "total": len(d["cc64"]),
            "down": sum(v >= 64 for _, _, v in d["cc64"]),
            "up": sum(v < 64 for _, _, v in d["cc64"]),
        },
        "length_ticks_960": d["length"],
        "tempo_map": [[t, round(mido.tempo2bpm(u), 3)] for t, u in d["tempo_map"]],
    }


def compare(a, b, c):
    data = {"A": a, "B": b, "C": c}
    errors = [f"{k}: {e}" for k, d in data.items() for e in d["errors"]]
    errors += [f"{k}: no notes" for k, d in data.items() if not d["notes"]]
    for k in "BC":
        # TOL also absorbs rounding/end-of-track jitter between files
        if abs(data[k]["length"] - a["length"]) > TOL:
            errors.append(f"{k}: length differs from A ({data[k]['length']} vs {a['length']} ticks)")
        x, y = a["tempo_map"], data[k]["tempo_map"]
        if len(x) != len(y) or any(abs(s - t) > TOL or u != v for (s, u), (t, v) in zip(x, y)):
            errors.append(f"{k}: tempo differs from A")
    # "note stream" = onset, end, channel, pitch, velocity; pedal is not included
    for k, other in (("A", a), ("B", b)):
        if c["notes"] == other["notes"]:
            errors.append(f"C: note stream identical to {k}")
    return {
        "ok": not errors,
        "errors": errors,
        "files": {k: metrics(d) for k, d in data.items()},
        "timing_similarity": {
            "A_vs_B": timing(a, b),
            "A_vs_C": timing(a, c),
            "B_vs_C": timing(b, c),
        },
    }


def self_test():
    def song(*events, ppq=480):
        mid = mido.MidiFile(ticks_per_beat=ppq)
        track = mido.MidiTrack(mido.Message(kind, time=dt, **kw) for kind, dt, kw in events)
        mid.tracks.append(track)
        return analyze(mid)

    def note(start, pitch=60, length=480):
        return song(("note_on", start, {"note": pitch}),
                    ("note_off", length, {"note": pitch}),
                    ("control_change", 960 - start - length, {"control": 64, "value": 0}))

    a, b, c = note(0), note(100), note(10)
    result = compare(a, b, c)
    assert result["ok"], result["errors"]
    assert result["timing_similarity"]["A_vs_C"]["f1"] == 1.0
    assert result["timing_similarity"]["A_vs_B"]["f1"] == 0.0
    assert not compare(a, b, a)["ok"] and not compare(a, b, b)["ok"]
    bad = song(("note_on", 0, {"note": 60}), ("note_on", 0, {"note": 60}),
               ("note_off", 0, {"note": 60}), ("note_off", 0, {"note": 61}),
               ("note_on", 0, {"note": 62}),
               ("control_change", 0, {"control": 64, "value": 127}))["errors"]
    for word in ("overlapping", "zero-length", "without note-on", "missing note-off", "sustain down"):
        assert any(word in e for e in bad), word
    print("self-test OK")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("A", help="reference MIDI")
    p.add_argument("B", help="baseline MIDI")
    p.add_argument("C", help="reference-influenced MIDI")
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    args = p.parse_args()
    try:
        data = [analyze(mido.MidiFile(f)) for f in (args.A, args.B, args.C)]
    except (OSError, EOFError, ValueError, KeyError) as e:
        p.error(f"cannot read MIDI: {e}")
    result = compare(*data)
    print(json.dumps(result, indent=2))
    sys.exit(0 if result["ok"] else 1)


if __name__ == "__main__":
    main()
