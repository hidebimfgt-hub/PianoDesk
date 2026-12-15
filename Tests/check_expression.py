#!/usr/bin/env python3
"""Compare piano MIDI before/after an expression pass against a chord guide.

usage: check_expression.py guide.mid before.mid after.mid | --self-test
Exit 0 = OK, 1 = structural error or before/after identical.
Assumes 4/4 throughout; guide has 2 block chords (+ bass) per bar.
"""
import sys

import mido

PPQ = 960
BAR, HALF = 4 * PPQ, 2 * PPQ
JITTER = 40  # ticks: one attack group / early-attack tolerance
SPLIT = 55   # >= right hand


def parse(mid):
    """-> (notes [(start, end, pitch, vel)], pedal [(tick, ch, value)], length, errors); ticks at PPQ 960."""
    events, length = [], 0
    for track in mid.tracks:
        tick = 0
        for msg in track:
            tick += msg.time
            t = round(tick * PPQ / mid.ticks_per_beat)
            if msg.type in ("note_on", "note_off"):
                on = msg.type == "note_on" and msg.velocity > 0
                events.append((t, int(on), msg))  # offs first at equal tick
            elif msg.type == "control_change" and msg.control == 64:
                events.append((t, 0, msg))
        length = max(length, round(tick * PPQ / mid.ticks_per_beat))

    notes, pedal, errors, held, down = [], [], [], {}, {}
    for t, on, m in sorted(events, key=lambda e: e[:2]):
        if m.type == "control_change":
            pedal.append((t, m.channel, m.value))
            down[m.channel] = m.value >= 64
            continue
        p = m.note
        if on:
            if not 21 <= p <= 108:
                errors.append(f"pitch {p} out of 21-108 at tick {t}")
            if p in held:  # across channels too: one piano key
                errors.append(f"duplicate/overlapping pitch {p} at tick {t}")
            held.setdefault(p, []).append((t, m.velocity, m.channel))
        else:
            stack = held.get(p, [])
            i = next((i for i, h in enumerate(stack) if h[2] == m.channel), None)
            if i is None:
                errors.append(f"note_off without note_on: pitch {p} at tick {t}")
                continue
            start, vel, _ = stack.pop(i)
            if t <= start:
                errors.append(f"zero-length note {p} at {start}")
            notes.append((start, t, p, vel))
            if not stack:
                del held[p]
    errors += [f"hanging note {p} from tick {h[0]}" for p, s in held.items() for h in s]
    errors += [f"hanging pedal on channel {c}" for c, d in down.items() if d]
    return sorted(notes), pedal, length, errors


def groups(notes):
    out = []
    for n in notes:  # sorted by start
        if out and n[0] - out[-1][0][0] <= JITTER:
            out[-1].append(n)
        else:
            out.append([n])
    return out


def metrics(notes, pedal, length, chords):
    right = groups([n for n in notes if n[2] >= SPLIT])
    left = groups([n for n in notes if n[2] < SPLIT])
    stretch = lambda gs: max((max(n[2] for n in g) - min(n[2] for n in g) for g in gs), default=0)
    leaps = [abs(max(n[2] for n in b) - max(n[2] for n in a))
             for a, b in zip(right, right[1:])
             if b[0][0] - max(n[1] for n in a) <= PPQ]  # rest > 1 beat breaks the line
    tops = [None] * -(-length // BAR)
    for start, _, p, _ in notes:
        i = min((start + JITTER) // BAR, len(tops) - 1)
        tops[i] = max(p, tops[i] or 0)
    def playable(group):
        keys = sorted(n[2] for n in group)
        return any(all(len(hand)<=5 and (not hand or hand[-1]-hand[0]<=12)
                       for hand in (keys[:i], keys[i:])) for i in range(len(keys)+1))
    presses, down = 0, {}
    for _, ch, v in pedal:
        presses += v >= 64 and not down.get(ch)
        down[ch] = v >= 64
    vels = [n[3] for n in notes] or [0]
    outside = sum(p % 12 not in chords.get((s + JITTER) // HALF, ()) for s, _, p, _ in notes)
    return {
        "notes": len(notes),
        "notes>=72": sum(n[2] >= 72 for n in notes),
        "max RH leap": max(leaps, default=0),
        "two-hand exceptions": sum(not playable(g) for g in groups(notes)),
        "max RH stretch": stretch(right),
        "max LH stretch": stretch(left),
        "velocity min": min(vels),
        "velocity mean": round(sum(vels) / len(vels), 1),
        "velocity max": max(vels),
        "pedal presses": presses,
        "pedal events": len(pedal),
        "outside-chord (info)": outside,
        "bar tops": tops,
    }


def chord_map(notes):
    """half-bar index -> pitch classes sounding there in the guide."""
    chords = {}
    for start, end, p, _ in notes:
        for i in range(start // HALF, (end - 1) // HALF + 1):
            if min(end, (i + 1) * HALF) - max(start, i * HALF) > JITTER:
                chords.setdefault(i, set()).add(p % 12)
    return chords


def check(guide, before, after):
    """MidiFiles -> (report lines, errors)."""
    data = {k: parse(m) for k, m in (("guide", guide), ("before", before), ("after", after))}
    errors = [f"{k}: {e}" for k, d in data.items() for e in d[3]]
    errors += [f"{k}: length {data[k][2]} != guide {data['guide'][2]}"
               for k in ("before", "after") if data[k][2] != data["guide"][2]]
    if data["before"][:3] == data["after"][:3]:
        errors.append("before and after are identical")
    chords = chord_map(data["guide"][0])
    b, a = (metrics(*data[k][:3], chords) for k in ("before", "after"))
    lines = [f"{'metric':22}{'before':>8}{'after':>8}{'diff':>8}"]
    lines += [f"{k:22}{b[k]:>8}{a[k]:>8}{round(a[k] - b[k], 1):>+8}" for k in b if k != "bar tops"]
    lines.append("bar tops (before -> after)")
    for i in range(max(len(b["bar tops"]), len(a["bar tops"]))):
        x, y = (m["bar tops"][i] if i < len(m["bar tops"]) else None for m in (b, a))
        diff = "" if x is None or y is None else f" ({y - x:+})"
        lines.append(f"  bar {i + 1}: {x or '-'} -> {y or '-'}{diff}")
    return lines, errors


def self_test():
    def song(notes, extra=()):
        ev = [(t, mido.Message(k, note=p, velocity=v)) for s, e, p, v in notes
              for t, k in ((s, "note_on"), (e, "note_off"))]
        ev += [(t, mido.Message("control_change", control=64, value=v)) for t, v in extra]
        mid, last = mido.MidiFile(ticks_per_beat=PPQ), 0
        track = mid.add_track()
        for t, m in sorted(ev, key=lambda e: (e[0], e[1].type == "note_on")):
            track.append(m.copy(time=t - last))
            last = t
        track.append(mido.MetaMessage("end_of_track", time=BAR - last))
        return mid

    base = [(0, 1920, p, 70) for p in (36, 60, 64, 67)] + [(1920, 3840, p, 70) for p in (43, 59, 62, 67)]
    guide, before = song(base), song(base, [(0, 127), (1900, 0)])
    after = song(base[:-1] + [(1920, 3840, 74, 90)], [(0, 127), (1900, 0)])
    lines, errors = check(guide, before, after)
    assert not errors, errors
    m = metrics(*parse(after)[:3], chord_map(parse(guide)[0]))
    assert (m["notes>=72"], m["max RH leap"], m["outside-chord (info)"], m["bar tops"]) == (1, 7, 0, [74]), m
    assert any("identical" in e for e in check(guide, before, before)[1])
    assert any("overlapping" in e for e in parse(song([(0, 960, 60, 70), (480, 1440, 60, 70)]))[3])
    assert any("hanging pedal" in e for e in parse(song(base, [(0, 127)]))[3])
    assert any("out of" in e for e in parse(song([(0, 960, 109, 70)]))[3])
    hang = song([])
    hang.tracks[0].insert(0, mido.Message("note_on", note=60))
    assert any("hanging note" in e for e in parse(hang)[3])
    print("self-test OK")


def main(argv):
    if argv == ["--self-test"]:
        self_test()
        return 0
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    lines, errors = check(*(mido.MidiFile(p) for p in argv))
    print("\n".join(lines))
    for e in errors:
        print("ERROR:", e, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
