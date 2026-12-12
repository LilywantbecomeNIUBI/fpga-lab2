import unittest
from dashboard import report,render
from tiny.reference import HERE,samples,inference,tokens
from infer import plan,verify,PMU
from link import decode,encode

class Phase4(unittest.TestCase):
    def test_replay(self):
        for cpu in (False,True):
            for fashion in (False,True):
                result,scores=report(cpu,fashion)
                self.assertEqual(result['RESULT'],9 if fashion else 7)
                self.assertIn('DONE',render(result,scores,cpu,fashion))
                if fashion:
                    self.assertEqual(result['CONFIG'],776)
                    self.assertEqual(result['CPU_CYCLES'],3477421 if cpu else 388280)
                    self.assertEqual(result['OVERLAP'],0 if cpu else 2592)
                    self.assertEqual(result['MAX4_COUNT'],0 if cpu else 1314)

    def test_tiny_unseen_combinations(self):
        model=(HERE/'model.bin').read_bytes()
        cases=list(samples(True))
        self.assertEqual(len(cases),64)
        self.assertFalse(set(cases)&set(samples(False)))
        for ids,label in cases:
            scores=inference(model,ids)
            self.assertEqual(scores.index(max(scores)),label)
        self.assertEqual(inference(model,tokens('请 关闭 客厅 风扇')),[-11118,-1449,-2819,11842])

    def test_bad_counter(self):
        from dashboard import EXAMPLES
        rows=plan(pmu=True)
        raw=bytearray.fromhex((EXAMPLES/'ego1_fashion.hex').read_text())
        _,scores=report(False,True)
        for key in PMU:
            i=next(i for i,(k,_) in enumerate(rows) if key==k)*8
            seq,cmd,v=decode(raw[i:i+8])
            with self.assertRaises(ValueError):
                verify(rows,raw[:i]+encode(seq,cmd,0)+raw[i+8:],scores,False)
