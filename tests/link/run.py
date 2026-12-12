"""UART bit-level regression using Python frames and the phase 1 GEMM oracle."""
import argparse
import json
import random
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from generated import soc as s
from gen import generate
from gemm import gemm, binary
from link import encode


def transcript(real=False, extended=False):
    events = []
    seq = 248  # exercise wrap
    prev = None

    def add(mode, req=0, reply=0):
        events.append(f'{mode} {req:016x} {reply:016x}')

    def frame(number, cmd, word):
        return int.from_bytes(encode(number, cmd, word), 'little')

    def txn(cmd, value=0, expected=0, nak=0):
        nonlocal seq, prev
        req = frame(seq, cmd, value)
        reply = frame(seq, s.CMD_NAK if nak else s.CMD_ACK, nak or expected)
        add(0, req, reply)
        if not nak:
            prev = (req, reply)
            seq = (seq+1) % 256

    def addr(reg):
        txn(s.CMD_ADDR, reg)

    def write(word):
        txn(s.CMD_WRITE, word)

    def read(word):
        txn(s.CMD_READ, 0, word)

    def expect(reg, word):
        addr(reg)
        read(word)

    def words(mat):
        raw = binary(mat, 'b')
        for i in range(0, len(raw), 4):
            yield int.from_bytes(raw[i:i+4], 'little')

    txn(s.CMD_READ, nak=s.NAK_ADDR)
    txn(s.CMD_ADDR, s.A_BASE+1, nak=s.NAK_ADDR)
    txn(s.CMD_ADDR, s.REG_CPU_CYCLES, nak=s.NAK_ADDR)
    txn(0xab, nak=s.NAK_INVALID)
    addr(s.A_BASE)
    # CRC mismatch, truncated payload, bad stop must not write or advance.
    bad = frame(seq, s.CMD_WRITE, 0xdeadbeef)
    add(1, bad ^ (1 << 56))
    add(2, bad)
    add(3, bad)
    write(0x0000a5ff)
    add(0, *prev)
    old = (seq-1) % 256
    add(0, frame(old,s.CMD_WRITE,1), frame(old,s.CMD_NAK,s.NAK_SEQ))
    write(0xfedcba98)
    addr(s.A_BASE)
    read(0x0000a5ff)
    add(0, *prev)
    read(0xfedcba98)
    addr(s.B_BASE + s.B_BYTES - 4)
    write(0x80007fff)
    txn(s.CMD_WRITE, 1, nak=s.NAK_INVALID)  # C is read-only
    expect(s.B_BASE + s.B_BYTES - 4, 0x80007fff)
    addr(s.REG_CTRL)
    txn(s.CMD_READ, nak=s.NAK_INVALID)
    txn(s.CMD_WRITE, 3, nak=s.NAK_INVALID)
    write(s.CTRL_START)  # zero dimensions
    txn(s.CMD_READ, 1, nak=s.NAK_INVALID)
    read(s.STATUS_ERROR)
    addr(s.REG_CTRL)
    write(s.CTRL_CLEAR)
    read(0)
    data = json.loads((ROOT/'examples/os4.json').read_text('utf8'))
    for reg, matrix in [(s.A_BASE, data['A']), (s.B_BASE, data['B'])]:
        addr(reg)
        for value in words(matrix):
            write(value)
        addr(reg)
        for value in words(matrix):
            read(value)
    addr(s.REG_M)
    for _ in range(3):
        write(4)
    add(4,1)  # hold busy through several slow transactions
    expect(s.REG_STATUS, s.STATUS_BUSY)
    addr(s.REG_M)
    txn(s.CMD_WRITE, 9, nak=s.NAK_BUSY)
    read(4)
    addr(s.B_BASE)
    txn(s.CMD_WRITE, 9, nak=s.NAK_BUSY)
    txn(s.CMD_READ, nak=s.NAK_BUSY)
    addr(s.REG_CTRL)
    txn(s.CMD_WRITE, s.CTRL_START, nak=s.NAK_BUSY)
    add(4,0)
    write(s.CTRL_START)
    add(0, *prev)  # retry after completion must not restart
    add(6,2)
    read(s.STATUS_DONE)
    addr(s.C_BASE)
    for row in gemm(data['A'], data['B']):
        for value in row:
            read(value & 0xffffffff)
    expect(s.REG_MAC_COUNT, 64)
    if not real:
        expect(s.REG_ACC_CYCLES, 24)
    expect(s.REG_STATUS, s.STATUS_DONE)
    if extended:
        # No reset between tasks: stale results and masked tail writes are observable.
        rng = random.Random(20261213)
        for m, k, n in [(3,5,7), (8,8,8), (1,17,1)]:
            a = [[rng.randrange(-128,128) for _ in range(k)] for _ in range(m)]
            b = [[rng.randrange(-128,128) for _ in range(n)] for _ in range(k)]
            for reg, matrix in [(s.A_BASE,a), (s.B_BASE,b)]:
                addr(reg)
                for value in words(matrix):
                    write(value)
            addr(s.REG_M)
            for dim in (m,k,n):
                write(dim)
            addr(s.REG_CTRL)
            write(s.CTRL_START)
            read(s.STATUS_DONE)
            expect(s.REG_MAC_COUNT,m*k*n)
            addr(s.C_BASE)
            for row in gemm(a,b):
                for value in row:
                    read(value & 0xffffffff)
        add(6,5)
    old = (seq-1) % 256
    add(5)
    add(0, prev[0], frame(old,s.CMD_NAK,s.NAK_ADDR))  # stale cache cleared
    expect(s.REG_STATUS, 0)
    return '\n'.join(events) + '\n'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--real', action='store_true', help='use real OS RTL instead of model')
    parser.add_argument('--div', type=int, default=8)
    parser.add_argument('--extended', action='store_true', help='add multi-tile jobs on real array')
    args = parser.parse_args()
    if args.extended:
        args.real = True
    generate(check=True)
    sources = sorted(Path('rtl/link').glob('*.v'))
    if args.real:
        sources += sorted(Path('rtl/array').glob('*.v'))
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        (work/'frames.txt').write_text(transcript(args.real, args.extended),encoding='ascii')
        subprocess.run(['iverilog', '-g2012', '-Wall', '-Igenerated', '-s', 'link_tb',
                        f'-Plink_tb.DIV={args.div}', '-o', work/'sim.vvp',
                        *(['-DREAL_ARRAY'] if args.real else []),
                        *sources, 'tests/link/link_tb.sv'], cwd=ROOT, check=True)
        print('DUT: ' + ('real OS array' if args.real else 'behavioral model'),flush=True)
        subprocess.run(['vvp','sim.vvp'],cwd=work,check=True,timeout=max(180, args.div*(3 if args.extended else 1)))


if __name__ == '__main__':
    main()
