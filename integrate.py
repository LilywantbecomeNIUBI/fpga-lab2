"""Build the standalone design in an ASCII temporary directory, with local course IP."""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import json
import shutil
import subprocess
import hashlib
from gen import ROOT, generate
from host import plan,verify

LAB = ROOT.parent/'实验一/工程/EGO1_UART回显'
OUT = ROOT/'out'
VIVADO = Path('E:/software/Vivado/2022.2/bin/vivado.bat')


def stage(work,board):
    generate(check=True)
    for d in ['generated','rtl','ip']:
        (work/d).mkdir()
    shutil.copyfile(ROOT/'generated/soc.vh',work/'generated/soc.vh')
    sources = [ROOT/'rtl/standalone.v',*sorted((ROOT/'rtl/array').glob('*.v')),
               *sorted((ROOT/'rtl/link').glob('*.v'))]
    if board:
        sources.append(ROOT/'board/ego1_gemm.v')
        shutil.copyfile(ROOT/'board/build.tcl',work/'build.tcl')
        shutil.copyfile(LAB/'ego1_led.xdc',work/'ego1.xdc')
        for ip in (LAB/'source/ip/src').glob('*.*v'):
            shutil.copyfile(ROOT/'board/sys_cmd_ctrl.v' if ip.name == 'sys_cmd_ctrl.v' else ip,work/'ip'/ip.name)
    for src in sources:
        shutil.copyfile(src,work/'rtl'/src.name)
    shutil.copyfile(ROOT/'tests/serial_tb.v',work/'serial_tb.v')


def simulate(work,board,gap_bits=60,burst=False):
    # Course IP uses Verilog-2005 identifiers. The testbench uses SV join_any.
    args = ['iverilog','-g2005','-Igenerated','-s','serial_tb','-o','sim']
    if board:
        args += ['-DBOARD',f'-Pserial_tb.GAP_BITS={gap_bits}']
    paths = [str(p.relative_to(work)) for d in ('rtl','ip') for p in sorted((work/d).iterdir())]
    subprocess.run(args+paths+['serial_tb.v'],cwd=work,check=True)
    jobs = ['os4'] if board else ['os4','gemm','tail','matrix8']
    frames = []
    cases = []
    if burst:
        jobs.append('split')
    for job in jobs:
        source = 'os4' if job=='split' else job
        data = json.loads((ROOT/f'examples/{source}.json').read_text('utf8'))
        rows = plan(data['A'],data['B'],(240+len(frames))%256,burst=burst,
                    k_chunk=3 if job=='split' else None)
        cases.append((job,rows,len(data['B'][0])))
        frames.extend(f'{len(req)} {req.hex()}' for _,req,_ in rows)
    (work/'requests.txt').write_text('\n'.join(frames)+'\n',encoding='ascii')
    run = subprocess.run(['vvp','sim'],cwd=work,text=True,stdout=subprocess.PIPE,timeout=240)
    if run.returncode:
        raise RuntimeError(run.stdout[-800:])
    got = [line[3:] for line in run.stdout.splitlines() if line.startswith('RX ')]
    if len(got) != len(frames):
        raise ValueError((len(got),len(frames)))
    for job,rows,n in cases:
        stats = verify(rows,' '.join(got[:len(rows)]),n)
        del got[:len(rows)]
        m = len(stats['C'])
        k = stats['macs']//(m*n)
        ready, expected = 3, 0
        for r in range(0,m,4):
            for col in range(0,n,4):
                ready = max(ready+k+9, expected)
                expected = ready + min(4,m-r)*min(4,n-col)
        if job=='split':
            expected = (3+3+9+16) + (3+1+9+16)
        if stats['cycles'] != expected:
            raise ValueError(stats)
        print('PASS', 'platform RTL' if board else 'UART RTL', job,
              len(rows),'frames',stats['macs'],'MACs',stats['cycles'],'cycles',flush=True)


def implement(work,exe):
    target = OUT/'vivado'
    target.mkdir(exist_ok=True)
    with (target/'build.log').open('wb') as log:
        proc = subprocess.run([str(exe),'-mode','batch','-source','build.tcl','-nojournal','-nolog'],
                              cwd=work,stdout=log,stderr=subprocess.STDOUT)
    for rpt in work.glob('*.rpt'):
        shutil.copyfile(rpt,target/rpt.name)
    proc.check_returncode()
    bit = target/'ego1_gemm.bit'
    shutil.copyfile(work/bit.name,bit)
    print('PASS implementation',bit,hashlib.sha256(bit.read_bytes()).hexdigest())


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--board',action='store_true',help='include platform serial wrapper')
    p.add_argument('--build',action='store_true',help='simulate wrapper, then implement in Vivado')
    p.add_argument('--vivado',type=Path,default=VIVADO)
    p.add_argument('--gap-bits',type=int,default=60,help='platform simulation only')
    p.add_argument('--burst',action='store_true',help='simulate grouped operand writes')
    args = p.parse_args()
    if args.gap_bits != 60 and (args.build or not args.board):
        p.error('--gap-bits requires --board without --build')
    OUT.mkdir(exist_ok=True)
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        board = args.board or args.build
        stage(work,board)
        simulate(work,board,args.gap_bits,args.burst)
        if args.build:
            implement(work,args.vivado)
