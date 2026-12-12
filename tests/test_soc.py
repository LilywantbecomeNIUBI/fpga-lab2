import unittest
from unittest.mock import Mock,patch
from cnn.reference import HERE,infer
from generated import soc as s
from infer import plan,verify,exchange
from link import encode,decode

class Soc(unittest.TestCase):
    def test_board_captures(self):
        _,scores=infer((HERE/'model.bin').read_bytes(),(HERE/'input.bin').read_bytes())
        for mode,name,cycles in [(0,'soc',501328),(1,'cpu',3470363)]:
            rows=plan(mode,32*mode)
            data=bytes.fromhex((HERE.parent/'examples'/f'ego1_{name}.hex').read_text())
            port=Mock()
            port.write.side_effect=len
            port.read.side_effect=[data[i:i+8] for i in range(0,len(data),8)]
            with patch('infer.time.sleep'),patch('infer.time.perf_counter_ns',side_effect=range(44)):
                raw,ms=exchange(port,rows)
            self.assertEqual(raw,data)
            self.assertEqual(ms,22/1e6)
            self.assertEqual([call.args[0] for call in port.write.call_args_list],[r for _,r in rows])
            stats=verify(rows,raw,scores,mode)
            self.assertEqual(stats['CPU_CYCLES'],cycles)
            self.assertEqual(stats['matrix_ms'],59.94796 if mode else 0.35038)

    def test_reference(self):
        model=(HERE/'model.bin').read_bytes()
        layers,score=infer(model,(HERE/'input.bin').read_bytes())
        self.assertEqual([len(x) for x in layers],[1352,400])
        self.assertEqual(score,[-4701,-2477,2769,3095,-7216,-9968,-22412,16581,-5611,-425])
        _,score=infer(model,(HERE/'second.bin').read_bytes())
        self.assertEqual(score.index(max(score)),2)

    def test_quantization_bounds(self):
        image=bytes(784)
        model=bytearray(5372)
        model[104]=model[1324]=1
        model[72:76]=(2**31-1).to_bytes(4,'little')
        layers,_=infer(model,image)
        self.assertEqual(layers[0][0],0)  # INT32 rounding addition wraps before ReLU
        for offset,bad in [(104,0),(1324,25),(5368,1)]:
            invalid=model.copy()
            invalid[offset]=bad
            with self.assertRaises(ValueError):
                infer(invalid,image)

    def test_protocol(self):
        rows=plan(0,249,[(s.MODEL_BASE,bytes(5372)),(s.ACT0_BASE,bytes(784))])
        self.assertEqual(len(rows),73)
        self.assertEqual([r[1] for _,r in rows],[(249+i)%256 for i in range(73)])
        self.assertEqual(decode(rows[-1][1]),(65,s.CMD_PEEK,s.REG_LOGITS+36))
        score=list(range(10))
        vals=dict(RESULT=9,RUN_STATUS=2,CPU_CYCLES=500000,ACC_CYCLES=17519,
                  MAC_COUNT=192064,DMA_CYCLES=10210,DMA_WAIT=5105,LAYER1=1,LAYER2=2,FC=3)
        raw=b''.join(encode(r[1],s.CMD_ACK,int(k) if k.isdigit() else vals.get(k,0)) for k,r in rows)
        self.assertEqual(verify(rows,raw,score,0)['RESULT'],9)
        for bad in [raw[:-1],raw[8:]+raw[:8],raw[:-8]+encode(65,s.CMD_ACK,8)]:
            with self.assertRaises(ValueError):
                verify(rows,bad,score,0)
