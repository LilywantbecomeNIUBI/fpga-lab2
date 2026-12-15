"""WB differential test for MAX4, REQUANT and PACK4, including load-use on the second source."""
from pathlib import Path
from random import Random
from tempfile import TemporaryDirectory
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
from generated.soc import INSN_MAX4, REQUANT_F3, PACK4_F3
from run import compile_sim,simulate


def test(folder):
    rng=Random(414)
    code=[0xcfb7,0x113]  # lui x31,0xc
    data=[0x807fff00,0x7f8000ff]+[rng.getrandbits(32) for _ in range(510)]
    data[:10]=[0x807fff00,0x7f8000ff,0x7fffffff,0,0x80000000,0xffffffff,31,32,95,0]
    expected=[]
    previous=0
    for i,value in enumerate(data):
        code.append(i<<22 | 31<<15 | 2<<12 | 1<<7 | 3)
        for left,right in [(2,1),(1,2)]:
            code.append(right<<20 | left<<15 | 2<<7 | INSN_MAX4)
            def lane(x,j):
                return ((x>>j)&255)^128
            previous=sum((max(lane(previous,j),lane(value,j))^128)<<j for j in range(0,32,8))
            expected.append(previous)
        # Reset the running maximum regularly so random inputs exercise both sides.
        if i%2:
            code.append(0x113)
            previous=0
    # Back-to-back loads, dependency on both inputs, shifts including 0/31.
    for i in range(512):
        j=(i+1)%512
        code.extend([i<<22 | 31<<15 | 2<<12 | 1<<7 | 3,
                     j<<22 | 31<<15 | 2<<12 | 2<<7 | 3])
        a,b=data[i],data[j]
        shift=i%32
        def signed(x):
            return (x^0x80000000)-0x80000000
        z=signed(a)+signed(b)
        rounded=signed((z+((1<<shift)>>1))&0xffffffff)>>shift
        for func,imm in [(REQUANT_F3,shift),(PACK4_F3,0)]:
            code.append(imm<<25 | 2<<20 | 1<<15 | func<<12 | 3<<7 | INSN_MAX4)
        expected.extend([min(127,max(0,rounded)),
                         (a&255)|((a>>8)&0xff00)|((b&255)<<16)|((b&0xff0000)<<8)])
    code.extend([0x100093,0x13,0x13,0xfe102823,0x6f])
    code+=[0]*(0xc000//4-len(code))+data
    compile_sim(folder,INSN_MAX4)
    for flags in [('+fast',),()]:
        out=simulate(folder,code,'+trace',*flags)
        got=[int(v[4],16) for v in map(str.split,out.splitlines())
             if v and v[0]=='T' and int(v[2],16)&127==INSN_MAX4]
        assert got==expected,(got[:8],expected[:8])
    print('PASS MAX4/REQUANT/PACK4',len(expected),'instructions per memory profile')


if __name__=='__main__':
    with TemporaryDirectory() as tmp:
        test(Path(tmp))
