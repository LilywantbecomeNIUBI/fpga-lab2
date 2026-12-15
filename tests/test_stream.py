import unittest
from cnn.reference import HERE, infer
from dashboard import render
from infer import plan, verify
from link import decode, encode


class Stream(unittest.TestCase):
    def test_board_sequence(self):
        assets=HERE/'fashion'
        _,scores=infer((assets/'model.bin').read_bytes(),(assets/'input.bin').read_bytes())
        folder=HERE.parent/'examples'
        results=[]
        for i,name in enumerate(('fashion','cpu','repeat')):
            raw=bytes.fromhex((folder/f'ego1_stream_{name}.hex').read_text())
            cpu=int(i==1)
            result=verify(plan(cpu,i*32,pmu=True),raw,scores,cpu)
            self.assertEqual(result['CONFIG'],0xF08)
            self.assertEqual(result['CPU_CYCLES'],3675109 if cpu else 15664)
            results.append(result)
            if i==0:
                self.assertEqual(raw,bytes.fromhex((folder/'rtl_stream_fashion.hex').read_text()))
        self.assertEqual(results[0],results[2])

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
