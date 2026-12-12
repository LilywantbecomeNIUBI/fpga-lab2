import ctypes
import json
from pathlib import Path
import random
import tempfile
import unittest
from unittest.mock import Mock

import budget
import gemm
import gen
import link
import uart
from generated import soc as s


class Numeric(unittest.TestCase):
    def test_all_signed_products(self):
        codes = list(range(-128, 128))
        self.assertEqual(gemm.gemm([[x] for x in codes], [codes]),
                         [[x*y for y in codes] for x in codes])

    def test_overflow(self):
        for r, length in [(-128, 131072), (127, 132105)]:
            val = -128*r*length
            self.assertNotEqual(ctypes.c_int32(val).value, val)
            self.assertEqual(gemm.gemm([[-128]*length], [[r]]*length),
                             [[ctypes.c_int32(val).value]])

    def test_bad_input(self):
        for a in ([], [[]], [[1], [1, 1]], [[-129]], [[128]], [[True]], [[2.0]], [[1, 2]]):
            with self.subTest(a=a), self.assertRaises(ValueError):
                gemm.gemm(a, [[1]])
        with self.assertRaises(ValueError):
            gemm.gemm([[1]], [[0, 1], [1]])

    def test_random_matrices(self):
        rng = random.Random(20261213)
        for m,k,n in [(4,4,4), (8,8,8), (3,17,5), (16,256,16)] + [
                rng.sample(range(1,14), 3) for _ in range(64)]:
            a,b = [[[rng.randrange(-128,128) for _ in range(cols)] for _ in range(rows)]
                   for rows,cols in [(m,k), (k,n)]]
            ref = [[0]*n for _ in range(m)]
            for t in range(k):
                for i in range(m):
                    for j in range(n):
                        ref[i][j] = ctypes.c_int32(ref[i][j] + a[i][t]*b[t][j]).value
            self.assertEqual(gemm.gemm(a,b), ref)

    def test_export(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            gemm.export([[-128,127],[1,2]], [[1],[-1]], path)
            self.assertEqual((path/'A.bin').read_bytes(), bytes.fromhex('807f0102'))
            self.assertEqual((path/'C.bin').read_bytes(), bytes.fromhex('01ffffff ffffffff'))
            self.assertEqual((path/'C.mem').read_text().split(), ['ffffff01','ffffffff'])
            self.assertEqual((path/'dims.mem').read_text().split(), ['00000002']*2+['00000001'])
            with self.assertRaises(ValueError):
                gemm.export([[0]]*33, [[0]*32], path)


class Interface(unittest.TestCase):
    def test_sources(self):
        gen.generate(check=True)
        self.assertEqual((s.PE_SIDE, s.INPUT_BITS, s.ACC_BITS, s.FRAME_BYTES), (4,8,32,8))
        self.assertEqual(s.REG_CTRL, s.MMIO_BASE)
        self.assertEqual(s.UART_BAUD, 230400)

    def test_collision(self):
        for group, name, entry in [('memory','B',['0x10000',4]), ('regs','K',[8,'rw']),
                                   ('regs','CTRL',[2,'wo']), ('commands','READ',1)]:
            data = json.loads((gen.ROOT/'interface.json').read_text('utf8'))
            data[group][name] = entry
            with self.assertRaises(ValueError):
                gen.constants(data)

    def test_storage(self):
        need, sizes, blocks, total = budget.plan()
        self.assertEqual((need['MODEL'], need['ACT1']), (5632,5408))
        self.assertEqual(sum(sizes.values()), 81920)
        self.assertEqual(total[-1], 22)
        self.assertEqual([blocks[k] for k in 'ABC'], [2,2,1])


class Uart(unittest.TestCase):
    def test_web_windows(self):
        text = (gen.ROOT / 'examples/ego1_echo.hex').read_text('utf8')
        uart.verify_web(text)
        for bad in (text.splitlines()[1], text.replace('00 ff', '01 ff', 1)):
            with self.assertRaises(ValueError):
                uart.verify_web(bad)

    def test_echo(self):
        port = Mock(in_waiting=0)
        port.write.return_value = 8
        port.read.side_effect = list(uart.packets())
        uart.echo(port)
        self.assertEqual(port.write.call_count, 16)
        port.read.side_effect = [b'']
        with self.assertRaises(IOError):
            uart.echo(port)

    def test_crc_and_endian(self):
        self.assertEqual(link.crc8(b'123456789'), 0xf4)
        raw = link.encode(255,s.CMD_WRITE,0x12345678)
        self.assertEqual(raw[:7], bytes.fromhex('a5ff0278563412'))
        self.assertEqual(link.decode(raw), (255,2,0x12345678))
        for i in range(64):
            corrupt = bytearray(raw)
            corrupt[i//8] ^= 1 << (i%8)
            with self.assertRaises(ValueError):
                link.decode(corrupt)

    def test_retry(self):
        port = Mock()
        port.write.return_value = 8
        port.read.side_effect = [b'', bytes(8), link.encode(0,s.CMD_ACK,1),
                                 link.encode(1,s.CMD_ACK,0x80000000)]
        self.assertEqual(link.transaction(port,1,s.CMD_READ), 2**31)
        self.assertEqual(port.write.call_count, 4)
        self.assertEqual(len({c.args[0] for c in port.write.call_args_list}),1)

    def test_failures(self):
        port = Mock()
        port.write.return_value = 8
        port.read.return_value = link.encode(1,s.CMD_NAK,2)
        with self.assertRaises(IOError):
            link.transaction(port,1,s.CMD_WRITE,123)
        self.assertEqual(port.write.call_count,1)
        port.read.return_value = b''
        with self.assertRaises(TimeoutError):
            link.transaction(port,1,s.CMD_WRITE,123)
        self.assertEqual(port.write.call_count,5)
