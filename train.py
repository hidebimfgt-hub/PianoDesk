"""Fit local velocity regressors at build time. No MIDI or model rows ship with the app."""
from pathlib import Path
from statistics import median
import json
root=Path(__file__).resolve().parent
a,b,c=[json.loads((root.parent/'work'/p/'model.json').read_text()) for p in ('','live','shoe')]
sets=[[a['soft'],b['A1'],c['Intro']],[a['rise'],b['B'],c['B2']],[a['full'],b['C'],c['A2']]]
table=[]
for group in sets:
 rows=[r for model in group for r in model['rows']]
 print(len(rows),'samples')
 for slot in range(16):
  for pitch in range(24,109,3):
   def distance(r):
    return abs(r[1]-pitch)/9+3*((pitch<53)!=(r[1]<53))+1.3*(r[0]!=slot)+2*((r[0]-slot)%4!=0)+3*((slot%4==0)!=(r[0]%4==0))
   near=sorted(rows,key=distance)[:15]
   table.append(round(median(x[6] for x in near)))
(root/'Resources'/'Velocity.json').write_text(json.dumps(table,separators=(',',':')))
