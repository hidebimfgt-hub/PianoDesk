"""Synthetic source tests. Run from the repository root with mido and numpy."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import mido
from Tools.learn_phrases import song
from Tools.learn_feels import classify, features, samples


class Phrases(unittest.TestCase):
    def test_reject_unreadable_labels(self):
        with self.assertRaisesRegex(ValueError, 'feel names'):
            classify({'bars':[]},{'unknown':[1,2]})

    def test_meter_exclusions_and_pedal(self):
        with TemporaryDirectory() as root:
            path = Path(root)
            mid = mido.MidiFile(ticks_per_beat=480)
            t = mid.add_track('piano')
            for bar in range(5):
                if bar==3:
                    t.append(mido.MetaMessage('time_signature',numerator=3,denominator=4))
                if bar==0:
                    t.append(mido.Message('control_change',control=64,value=127))
                if bar==1:
                    t.append(mido.Message('control_change',control=64,value=0))
                for n in [40,55,64,76]:
                    t.append(mido.Message('note_on',note=n,velocity=86))
                for n in [40,55,64,76]:
                    t.append(mido.Message('note_off',note=n,time=(1920 if bar<3 else 1440) if n==40 else 0))
            mid.save(path/'p.mid')
            (path/'chart.json').write_text(json.dumps({'chart':{'1':{'events':[{'start16':0,'chord':'C/E'}]}}}))
            bars=song(dict(file='p.mid',piano='piano',bpm=90,exclude=[[2,2]],chart='chart.json'),path,path,0)
            self.assertEqual([b['bar'] for b in bars],[1,3,4,5])
            self.assertEqual([b['span'] for b in bars],[3840,3840,2880,2880])
            self.assertTrue(bars[0]['measure']['notes'][0]['bass'])
            self.assertEqual(features(bars[0])[2],1)
            self.assertEqual(features(bars[1])[2],0)
            self.assertEqual(list(samples(bars)),[])
            for i,b in enumerate(bars):
                b['bar']=i+1
                b['span']=3840
            self.assertEqual(len(list(samples(bars))),1)


if __name__=='__main__':
    unittest.main()
