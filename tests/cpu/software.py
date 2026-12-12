"""Run an RV32I + Zmmul assembly kernel in the isolated CPU testbench."""
import argparse
import json
from pathlib import Path
import struct
import sys
import tempfile

from run import HERE, ROOT, assemble, compile_sim, simulate
sys.path.insert(0,str(ROOT))
from generated import soc
from gemm import shape, binary, gemm


def check(path, zig, work):
    job = json.loads(path.read_text('utf-8-sig'))
    a,b = job['A'],job['B']
    m,k = shape(a)
    kb,n = shape(b)
    base = soc.DMEM_BASE
    # Two packed byte arrays followed by aligned signed result words.
    c_addr = (base+m*k+k*n+3) & ~3
    if k!=kb or c_addr+4*m*n > base+soc.DMEM_BYTES or m*k*n>4096:
        raise ValueError('incompatible input or exceeds CPU regression budget')
    cfg = dict(BASE_A=base,BASE_B=base+m*k,BASE_C=c_addr,ROWS=m,INNER=k,COLS=n)
    src = work/'job.S'
    src.write_text(''.join(f'#define {name} {val}\n' for name,val in cfg.items()) +
                   (HERE/'kernel.S').read_text('ascii'), encoding='ascii')
    code = assemble(src,work,zig,ROOT)
    if len(code)*4>soc.IMEM_BYTES or soc.IMEM_BASE!=0:
        raise ValueError('unsupported test memory map')
    image = bytearray(c_addr)
    image[:4*len(code)] = b''.join(struct.pack('<I',x) for x in code)
    image[base:base+m*k+k*n] = binary(a,'b') + binary(b,'b')
    program = [word for word, in struct.iter_unpack('<I', image)]
    expected = [(c_addr+4*(i*n+j),value & 0xffffffff)
                for i,row in enumerate(gemm(a,b)) for j,value in enumerate(row)]
    for opts in [('+fast',), ()]:
        log = simulate(work,program,'+gemm',*opts)
        stores = [tuple(int(x,16) for x in line.split()[1:]) for line in log.splitlines()
                  if line.startswith('C ')]
        if stores != expected:
            raise AssertionError(f'{path.name}: stores {stores[:16]} vs expected {expected[:16]}')
        stats = next(line for line in log.splitlines() if line.startswith('PASS'))
        print(path.name, f'{m}x{k}x{n}', len(stores), 'results', 'fast' if opts else 'wait', stats)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('jobs',nargs='*',type=Path,
                        default=[ROOT/'examples/os4.json',ROOT/'examples/gemm.json'])
    parser.add_argument('--zig',type=Path,default=ROOT/'.venv/Lib/site-packages/ziglang/zig.exe')
    args=parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        work=Path(tmp)
        compile_sim(work)
        for job in args.jobs:
            check(job,args.zig.resolve(),work)
