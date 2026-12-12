"""Run from the lab root. All jobs are local. Builds are serialized."""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse,subprocess,sys

ROOT=Path(__file__).resolve().parent

def execute(*args):
    print('>',*args,flush=True)
    subprocess.run(args,cwd=ROOT,check=True)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('--full',action='store_true',help='include Zig, upstream ISA, full SoC and Tiny tests')
    p.add_argument('--build',action='store_true',help='also run Vivado sequentially for three SoC configurations')
    args=p.parse_args()
    with TemporaryDirectory() as tmp:
        exe=Path(tmp)/'pair'
        execute('iverilog','-g2005','-s','pair_tb','-o',exe,'rtl/array/os_pair.v',
                'rtl/packed_mul.v','tests/packing/pair.v')
        execute('vvp',exe)
    jobs=['gen.py --check','-m unittest discover -s tests','tests/cpu/custom.py',
          'tests/array/run.py --side 8','tests/array/run.py --side 8 --packed',
          'tests/array/run.py --side 4 --packed','tests/research/run.py','tiny/reference.py',
          'infer.py --fashion --pmu --verify examples/ego1_fashion.hex',
          'infer.py --fashion --pmu --cpu --seq 32 --verify examples/ego1_fashion_cpu.hex']
    if args.full or args.build:
        jobs+=['regress.py --full','tests/packing/run.py --all','soc.py --cpu','tests/soc/upload.py',
               'tiny/run.py --all','soc.py --side 8 --packed --fast',
               'soc.py --side 8 --packed --fast --fashion --panel']
        action=' --build' if args.build else ' --board'
        jobs+=[profile+action for profile in ['soc.py --side 8','soc.py --side 8 --packed',
                                             'soc.py --side 8 --packed --fast --fashion']]
    for job in jobs:
        execute(sys.executable,*job.split())
    print('PASS phase 4')
