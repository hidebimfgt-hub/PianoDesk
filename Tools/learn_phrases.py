"""Offline MIDI phrase index. Usage: learn_phrases.py manifest.json midi_dir chart_dir output.json
Manifest is an array of {file, piano (track name), bpm, optional chart, melody,
transpose, exclude: [[first,last],...]}. Chart times and guide notes are at 480 PPQ.
Only piano gestures and aggregate melody activity go into the local index.
"""
import collections
import hashlib
import json
from pathlib import Path
from statistics import mean, median
import sys

import mido


def extract(mid, name, transpose=0):
    notes, pedal = [], []
    for track in mid.tracks:
        if track.name != name:
            continue
        t = 0
        held = collections.defaultdict(collections.deque)
        for msg in track:
            t += msg.time
            if msg.type == "note_on" and msg.velocity:
                held[msg.channel, msg.note].append((t, msg.velocity))
            elif msg.type in ("note_on", "note_off"):
                start, vel = held[msg.channel, msg.note].popleft()
                notes.append((start, msg.note + transpose, vel, t-start))
            elif msg.type == "control_change" and msg.control == 64:
                pedal.append((t, msg.value))
        if any(held.values()):
            raise ValueError("Missing release in " + name)
    if not notes:
        raise ValueError("Empty piano or guide track: " + name)
    return sorted(notes), sorted(pedal)


def measures(mid, end):
    changes = {0: (4, 4)}
    for tr in mid.tracks:
        t = 0
        for msg in tr:
            t += msg.time
            if msg.type == 'time_signature':
                changes[t] = msg.numerator, msg.denominator
    t, number = 0, 1
    while t <= end:
        if t in changes:
            meter = changes[t]
        if meter not in [(3, 4), (4, 4)]:
            raise ValueError("Use 3/4 or 4/4")
        stop = t + 480*meter[0]
        if any(t < off < stop for off in changes):
            raise ValueError("Time signature change inside a bar")
        yield number, t, stop
        t, number = stop, number+1


def pitch(symbol):
    return ('C D EF G A B'.index(symbol[0]) + {'b': -1, '#': 1}.get(symbol[1:2], 0)) % 12


def infer(notes):
    # Low voice and sustained triad coverage for instrumental bars without a chart.
    low = min(n[1] for n in notes) % 12
    weights = collections.Counter()
    for _, p, v, dur in notes:
        weights[p % 12] += (min(dur, 480)+80)*v
    def fit(root):
        return (weights[root] + max(weights[(root+3)%12], weights[(root+4)%12])
                + weights[(root+7)%12] + .2*sum(weights.values())*(root==low))
    return max(range(12), key=fit), low


def features(notes):
    groups = []
    for n in notes:
        if not groups or n['tick']-groups[-1][0]['tick'] > 40:
            groups.append([])
        groups[-1].append(n)
    upper = [(g[0]['tick'], max(n['pitch'] for n in g)) for g in groups
             if any(n['pitch'] >= 55 for n in g)]
    changes = [abs(b-a) for (s,a),(t,b) in zip(upper,upper[1:]) if t-s <= 960]
    widths = [max(n['pitch'] for n in g)-min(n['pitch'] for n in g) for g in groups]
    return dict(top=max(n['pitch'] for n in notes), leap=max(changes,default=0),
                high=sum(n['pitch']>=72 for n in notes), width=max(widths),
                attacks=len(groups), velocity=round(mean(n['velocity'] for n in notes)),
                duration=round(median(n['length'] for n in notes)),
                offbeat=sum(100 < g[0]['tick']%960 < 860 for g in groups))


def song(spec, folder, charts, song_id):
    mid = mido.MidiFile(folder/spec['file'])
    if mid.ticks_per_beat != 480:
        raise ValueError("Expected Logic export at 480 PPQ")
    data = json.loads((charts/spec['chart']).read_text()) if 'chart' in spec else {}
    chart = data.get('chart', data.get('barMap', {}))
    piano, pedal = extract(mid, spec['piano'], spec.get('transpose', 0))
    melody = extract(mid, spec['melody'])[0] if spec.get('melody') else data.get('guide', [])
    excluded = spec.get('exclude', [])
    rows, skipped, duplicates, anchored = [], 0, 0, 0
    for bar, start, end in measures(mid, piano[-1][0]):
        raw = [n for n in piano if start<=n[0]<end]
        if any(a<=bar<=b for a,b in excluded):
            skipped += len(raw)
            continue
        if not raw:
            continue
        keys = {}
        for t,p,v,d in raw:
            if not 21<=p<=108 or d<=0:
                raise ValueError((bar,t,p,d))
            keys[t,p] = max((v,d),keys.get((t,p),(0,0)))
        duplicates += len(raw)-len(keys)
        events = chart.get(str(bar),{}).get('events',[])
        anchors = [(start+120*e['start16'],pitch(e['chord']),pitch(e['chord'].split('/')[-1]))
                   for e in events]
        anchors.sort()
        if anchors:
            anchored += 1
        fallback = infer(raw)
        for offset in [0,(end-start)//2]:
            time = start+offset
            part = [n for n in raw if time<=n[0]<time+(end-start)//2]
            if not events or time < anchors[0][0]:
                anchors.append((time,*(infer(part) if part else fallback)))
        notes = []
        split = min(57,max(45,(min(x[1] for x in raw)+median(x[1] for x in raw))//2+1))
        for (t,p),(v,d) in sorted(keys.items()):
            _,root,low = max((a for a in anchors if a[0]<=t),default=(start,*fallback))
            notes.append(dict(tick=(t-start)*2, pitch=p, velocity=v, length=2*d,
                              degree=(p-root)%12, left=p<split, bass=p<split and p%12==low))
        foot = [dict(tick=2*(t-start),value=v) for t,v in pedal if start<=t<end]
        initial = next((v for t,v in reversed(pedal) if t<start),0)
        # Occupancy of the guide on each eighth note, retaining rests and sustained syllables.
        activity = sum(any(t<=x<t+d for t,_,_,d in melody) for x in range(start,end,240))
        signature = [(round(n['tick']/60),n['pitch']) for n in notes]
        shape = hashlib.sha256(str(signature).encode()).hexdigest()[:16]
        rows.append(dict(song=song_id,bar=bar,bpm=spec['bpm'],span=(end-start)*2,
                         activity=activity,shape=shape,initial=initial,
                         measure=dict(notes=notes,pedal=foot), **features(notes)))
    print(song_id, 'raw',len(piano),'excluded',skipped,'unisons',duplicates,'active',len(rows),
          'charted',anchored,'notes',sum(len(r['measure']['notes']) for r in rows),
          'high',sum(r['high'] for r in rows),'max',max(r['top'] for r in rows),
          'distinct',len(set(r['shape'] for r in rows)))
    return rows


if __name__ == '__main__':
    manifest, folder, charts, out = map(Path, sys.argv[1:])
    bars = [bar for i, spec in enumerate(json.loads(manifest.read_text()))
            for bar in song(spec,folder,charts,i)]
    out.write_text(json.dumps(dict(version=1,bars=bars),separators=(',',':')))
