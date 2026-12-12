"""Stage 2 acceptance entry point. No device access."""
from pathlib import Path
from subprocess import run
import argparse
import sys

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--full',action='store_true',help='add Zig/upstream ISA and course IP tests')
    p.add_argument('--baud',action='store_true',help='also run 434 clocks per UART bit')
    args = p.parse_args()
    tests = ['gen.py --check','-m unittest discover -s tests','tests/array/run.py',
             'tests/link/run.py','tests/link/run.py --extended','integrate.py','tests/cpu/diff.py']
    if args.full:
        tests += ['tests/cpu/run.py --upstream','tests/cpu/software.py','integrate.py --board']
    if args.baud:
        tests += ['tests/link/run.py --real --div 434']
    for cmd in tests:
        print('>>>',cmd,flush=True)
        run([sys.executable,*cmd.split()], cwd=Path(__file__).resolve().parent, check=True)
    print('PASS stage 2 local regression')
