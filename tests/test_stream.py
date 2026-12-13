import unittest
from cnn.reference import HERE, infer
from dashboard import render
from infer import plan, verify
from link import decode, encode


class Stream(unittest.TestCase):
    def test_rtl_capture(self):
        assets=HERE/'fashion'
        _,scores=infer((assets/'model.bin').read_bytes(),(assets/'input.bin').read_bytes())
        rows=plan(pmu=True)
        raw=bytes.fromhex((HERE.parent/'examples/rtl_stream_fashion.hex').read_text())
        result=verify(rows,raw,scores,0)
        self.assertEqual(result['CPU_CYCLES'],15664)
        self.assertEqual(result['ms'],0.15664)
        self.assertEqual(result['MAX4_COUNT'],0)
        self.assertEqual(result['OVERLAP'],6921)
        self.assertIn('100 MHz',render(result,scores,False,True))
        for key in ('DMA_CYCLES','DMA_WAIT','MAX4_COUNT','OVERLAP','CONFIG'):
            pos=next(i for i,(k,_) in enumerate(rows) if k==key)*8
            seq,cmd,value=decode(raw[pos:pos+8])
            wrong=value^1024 if key=='CONFIG' else int(value==0)
            with self.assertRaises(ValueError):
                verify(rows,raw[:pos]+encode(seq,cmd,wrong)+raw[pos+8:],scores,0)
