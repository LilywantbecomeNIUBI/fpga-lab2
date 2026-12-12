"""Independent experiments, no dependency on remote SRAM availability."""
from pathlib import Path
from random import Random
from subprocess import run
from tempfile import TemporaryDirectory

ROOT=Path(__file__).resolve().parents[2]

def pack(values,bits):
    return ''.join(f'{x & ((1<<bits)-1):0{bits//4}x}' for x in reversed(values))

def vectors():
    rng=Random(472)
    for case in range(100):
        for width in (8,16):
            lo=-(1<<(width-1))
            def values():
                return [[lo if not case else rng.randrange(lo,-lo) for _ in range(4)] for _ in range(4)]
            a,b=values(),values()
            c=[[sum(x*y for x,y in zip(row,col)) for col in zip(*b)] for row in a]
            for is_mode in (0,1):
                fixed,stream,expected=(a,list(zip(*b)),list(zip(*c))) if is_mode else (b,a,c)
                yield f'{is_mode} {int(width==16)} '+pack(sum(fixed,[]),16)+'\n'+''.join(
                    pack(v,16)+' '+pack(w,32)+'\n' for v,w in zip(stream,expected))

if __name__=='__main__':
    with TemporaryDirectory() as tmp:
        rows=list(vectors())
        Path(tmp,'vectors.txt').write_text(str(len(rows))+'\n'+''.join(rows))
        for name in ['stationary','axi_sram']:
            run(['iverilog','-g2005','-s','tb','-o',Path(tmp,'sim'),
                 'rtl/research/'+name+'.v','tests/research/'+name+'.v'],cwd=ROOT,check=True)
            run(['vvp','sim'],cwd=tmp,check=True,timeout=30)
