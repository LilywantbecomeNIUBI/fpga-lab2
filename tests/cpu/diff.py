"""Deterministic RV32 register/memory differential test with WB trace checks."""
import random
import tempfile
from pathlib import Path

from run import compile_sim, simulate


MASK = 0xffffffff


def signed(x):
    return x if x < 1<<31 else x - (1<<32)


def build(seed, count):
    rng = random.Random(seed)
    code, trace = [], []
    regs = [0]*32
    mem = bytearray(rng.randbytes(256))
    initial = bytes(mem)

    def emit(insn, rd=0, value=0):
        if rd:
            regs[rd]=value & MASK
        trace.append((len(code)*4, insn, rd, regs[rd]))
        code.append(insn)

    # Reserved base register x31. Small register pool creates RAW/WAW chains.
    emit(0x0000cfb7, 31, 0xc000)
    for rd in range(1,16):
        n = rng.getrandbits(20)<<12
        emit(n | rd<<7 | 0x37, rd, n)
    prev=1
    for _ in range(count):
        rd, rs1, rs2 = (rng.randrange(16) for _ in range(3))
        if rng.randrange(2):
            rs1=prev
        if rng.randrange(3)==0:
            rs2=prev
        a, b = regs[rs1],regs[rs2]
        sa, sb = signed(a), signed(b)
        amount = b & 31
        op = rng.randrange(10)
        if op < 5:
            choices=[
                (0,0,a+b), (0,32,a-b), (1,0,a<<amount), (2,0,sa<sb),
                (3,0,a<b), (4,0,a^b), (5,0,a>>amount), (5,32,sa>>amount),
                (6,0,a|b), (7,0,a&b), (0,1,a*b), (1,1,(sa*sb)>>32),
                (2,1,(sa*b)>>32), (3,1,(a*b)>>32)
            ]
            f,g,val=rng.choice(choices)
            emit(g<<25 | rs2<<20 | rs1<<15 | f<<12 | rd<<7 | 0x33, rd,val)
        elif op == 5:
            imm=rng.randrange(-2048,2048)
            emit((imm & 4095)<<20 | rs1<<15 | rd<<7 | 0x13,rd,a+imm)
        elif op < 9:
            size=rng.randrange(3)
            width=1<<size
            offset=rng.randrange(0,len(mem),width)
            base=31<<15 | size<<12
            if op==6:
                emit((offset>>5)<<25 | rs2<<20 | base | (offset&31)<<7 | 0x23)
                mem[offset:offset+width]=b.to_bytes(4,'little')[:width]
                continue
            unsigned = int(size!=2 and rng.randrange(2))
            v=int.from_bytes(mem[offset:offset+width], 'little', signed=not unsigned)
            emit(offset<<20 | base | unsigned<<14 | rd<<7 | 3,rd,v)
        else:
            f,taken = rng.choice([(0,a==b),(1,a!=b),(4,sa<sb),
                                  (5,sa>=sb),(6,a<b),(7,a>=b)])
            emit(rs2<<20 | rs1<<15 | f<<12 | 8<<7 | 0x63)
            if taken:
                code.append(0xffffffff)  # wrong-path fault must not escape EX
            else:
                emit(rs1<<15 | rd<<7 | 0x13,rd,a)
        prev=rd
    for i in range(64):  # inspect every final memory word
        emit(i<<22 | 31<<15 | 2<<12 | 1<<7 | 3,1,int.from_bytes(mem[i*4:i*4+4],'little'))
    # Ensure all previous instructions retire before the exit store.
    emit(0x00100093,1,1)
    emit(0x00000013)
    emit(0x00000013)
    code += [0xfe102823,0x0000006f]
    if len(code)>0xc000//4:
        raise ValueError('program overlaps data')
    code += [0]*(0xc000//4-len(code))
    code += [int.from_bytes(initial[i:i+4],'little') for i in range(0,len(initial),4)]
    return code, trace


def check(work, seed, count):
    program, expected = build(seed, count)
    log=simulate(work,program,'+trace')
    actual=[tuple(int(value,16) for value in line.split()[1:])
            for line in log.splitlines() if line.startswith('T ')]
    if len(actual)!=len(expected):
        raise AssertionError(f'{seed} retire count {len(actual)} != {len(expected)}')
    for index,(want,got) in enumerate(zip(expected,actual)):
        if want!=got:
            raise AssertionError(f'{seed} WB #{index} expected {want}, got {got}')
    return len(expected)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        compile_sim(work)
        total=sum(check(work,seed,4096) for seed in range(8))
    print(f'PASS 8 seeds, {total} retired instructions matched (PC, insn, rd, data)')


if __name__=='__main__':
    main()
