import json
import unittest

from gen import ROOT
from host import plan, verify
from generated import soc as s
from link import encode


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
    def test_bad_job(self):
        with self.assertRaises(ValueError):
            plan([[1]]*1025,[[1]])
