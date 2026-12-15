"""Assign a feel to each usable 4/4 pair from learn_phrases.py.
Usage: learn_feels.py input.json labels.json output.json
Labels map stable family names to representative [song, bar] points reviewed
in this corpus. Do not rely on the arbitrary numeric order of k-means centers.
"""
import json
from pathlib import Path
from statistics import mean
import sys

import numpy as np


def features(bar):
    groups = []
    notes = bar['measure']['notes']
    for note in notes:
        if not groups or note['tick'] - groups[-1][0]['tick'] > 40:
            groups.append([])
        groups[-1].append(note)
    times = [g[0]['tick'] for g in groups]
    keys = [[x['pitch'] for x in g] for g in groups]
    pressed, last, state = 0, 0, bar['initial']
    for foot in bar['measure']['pedal']:
        if state >= 64:
            pressed += foot['tick'] - last
        state, last = foot['value'], foot['tick']
    if state >= 64:
        pressed += bar['span'] - last
    return [
        bar['velocity'], bar['duration'], pressed / bar['span'], len(notes),
        len(notes)/len(times), mean(len(k)==1 for k in keys), mean(len(k)>=3 for k in keys),
        mean(min(t%480, 480-t%480)>60 for t in times), bar['offbeat']/len(times),
        len(times), bar['top'], bar['leap'], bar['high']/len(notes), bar['width'],
        mean(min(k)<50 for k in keys), mean(any(n+12 in k for n in k) for k in keys),
        int(min(times)<140), np.std([n['velocity'] for n in notes])
    ]


def samples(bars):
    seen = set()
    for a, b in zip(bars,bars[1:]):
        if (a['span']!=3840 or a['span']!=b['span'] or a['song']!=b['song']
                or b['bar']!=a['bar']+1 or min(len(x['measure']['notes']) for x in (a,b))<4):
            continue
        key = (a['shape'], b['shape'])
        if key not in seen:
            seen.add(key)
            yield a, np.mean([features(a),features(b)],axis=0)


def cluster(values,k):
    z = np.clip((values-values.mean(0))/np.maximum(1e-9,values.std(0)),-2.7,2.7)
    best = float('inf')
    for seed in range(100):
        rng = np.random.default_rng(seed)
        centers = z[rng.choice(len(z),size=k,replace=False)]
        for _ in range(50):
            distances = ((z[:,None]-centers)**2).sum(2)
            which = distances.argmin(1)
            if len(set(which)) < k:
                break
            new = np.array([z[which==j].mean(0) for j in range(k)])
            if np.array_equal(centers,new):
                loss = distances.min(1).sum()
                if loss < best:
                    best, groups = loss, which
                break
            centers = new
    if not np.isfinite(best):
        raise ValueError('Insufficient distinct gestures')
    return groups


def classify(data, labels):
    expected = {'gentle','answer','space','pulse','broad','drive','flight'}
    if set(labels) != expected:
        raise ValueError(f'Unknown or missing feel names: {set(labels) ^ expected}')
    pairs = list(samples(data['bars']))
    if len(pairs)<len(labels):
        raise ValueError('Need at least seven distinct pairs')
    starts, vectors = zip(*pairs)
    x = np.array(vectors)
    which = cluster(x,len(labels))
    names = {}
    for name, point in labels.items():
        i = next((i for i,a in enumerate(starts) if [a['song'],a['bar']]==point),None)
        if i is None:
            raise ValueError(f'{name}: missing or duplicate example at {point}')
        names[which[i]] = name
    if len(names)!=len(labels):
        raise ValueError('Representative points overlap. Review cluster examples.')
    for bar, group in zip(starts,which):
        bar['feel'] = names[group]
    for group,name in names.items():
        subset = x[which==group]
        print(name,len(subset),' '.join(f'{v:.2f}' for v in subset.mean(0)))


if __name__=='__main__':
    src, labels, dest = map(Path,sys.argv[1:])
    data = json.loads(src.read_text())
    classify(data,json.loads(labels.read_text()))
    dest.write_text(json.dumps(data,separators=(',',':')))
