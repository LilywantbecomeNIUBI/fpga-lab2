import json
import unittest

from gen import ROOT
from host import plan, verify
from generated import soc as s
from link import encode, decode


class WebHost(unittest.TestCase):
    def test_verify(self):
        job = json.loads((ROOT/'examples/os4.json').read_text('utf8'))
        rows = plan(job['A'],job['B'],240)
        self.assertEqual(len(rows),38)
        replies = [encode(req[1],s.CMD_ACK,32 if word is None else word).hex()
                   for label,req,word in rows]
        self.assertEqual(verify(rows,'\n'.join(replies),4)['C'][0],[32512,-127,511,1020])
        for wrong in (replies[1:],replies[::-1],replies[:-1]+['00'*8],
                      replies[:-1]+[encode(21,s.CMD_ACK,81).hex()]):
            with self.assertRaises(ValueError):
                verify(rows,' '.join(wrong),4)
    def test_burst(self):
        from link import encode_burst, crc8
        rows = plan([[1]*129], [[-1]]*129, 254, burst=True)
        writes = [req for name,req,_ in rows if name=='B']
        self.assertEqual([len(req) for req in writes], [137,13])
        for req in writes:
            self.assertEqual(decode(req[:8])[1:],(s.CMD_BURST,(len(req)-9)//4))
            self.assertEqual(crc8(req[8:]),0)
        self.assertEqual(writes[1][8:-1],bytes([255,0,0,0]))
        for length in (0,3,132):
            with self.assertRaises(ValueError):
                encode_burst(0,bytes(length))

    def test_k_chunk(self):
        rows = plan([[-128]*4097],[[127]]*4097,burst=True,k_chunk=4096)
        self.assertEqual([decode(r)[2] for label,r,_ in rows if label=='start'],
                         [s.CTRL_START,s.CTRL_START|s.CTRL_ACCUM])
        self.assertEqual(rows[-1][2],(-128*127*4097)&0xffffffff)
        with self.assertRaises(ValueError):
            plan([[1,2]]*5,[[1],[1]],k_chunk=1)

    def test_bad_job(self):
        with self.assertRaises(ValueError):
            plan([[1]]*1025,[[1]])
