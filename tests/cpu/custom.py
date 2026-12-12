"""WB differential test for MAX4, including load-use on the second source."""
from pathlib import Path
from random import Random
from tempfile import TemporaryDirectory
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
from generated.soc import INSN_MAX4
from run import compile_sim,simulate


def test(folder):
    rng=Random(414)
    code=[0xcfb7,0x113]  # lui x31,0xc
    data=[0x807fff00,0x7f8000ff]+[rng.getrandbits(32) for _ in range(510)]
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
    code.extend([0x100093,0x13,0x13,0xfe102823,0x6f])
    code+=[0]*(0xc000//4-len(code))+data
    compile_sim(folder,INSN_MAX4)
    for flags in [('+fast',),()]:
        out=simulate(folder,code,'+trace',*flags)
        got=[int(v[4],16) for v in map(str.split,out.splitlines())
             if v and v[0]=='T' and int(v[2],16)&127==INSN_MAX4]
        assert got==expected,(got[:8],expected[:8])
    print('PASS MAX4',len(expected),'instructions per memory profile')


if __name__=='__main__':
    with TemporaryDirectory() as tmp:
        test(Path(tmp))
