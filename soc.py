"""Phase 3 firmware, RTL regression and EGO1 implementation."""
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import run
import shutil, argparse, struct, hashlib
from integrate import ROOT, OUT, VIVADO, stage
from generated import soc as s
from cnn.reference import infer

TARGET=OUT/'soc'
ZIG=ROOT/'.venv/Lib/site-packages/ziglang/zig.exe'

def firmware(w):
    for f in ['firmware/infer.c','firmware/start.S','firmware/soc.ld','generated/soc.h']:
        shutil.copy(ROOT/f,w)
    run([ZIG,'cc','-target','riscv32-freestanding','-mcpu=generic_rv32+m',
         '-O2','-fwrapv','-ffreestanding','-fno-pic','-fno-jump-tables','-nostdlib',
         '-Wl,-T,soc.ld','start.S','infer.c','-o','fw.elf'],cwd=w,check=True)
    run([ZIG,'objcopy','-O','binary','fw.elf','fw.bin'],cwd=w,check=True)
    fw=(w/'fw.bin').read_bytes()
    assert len(fw)<=0x7000
    image=bytearray(65536)
    image[:len(fw)]=fw
    model=(ROOT/'cnn/model.bin').read_bytes()
    sample=(ROOT/'cnn/input.bin').read_bytes()
    _,scores=infer(model,sample)
    image[s.MODEL_BASE:s.MODEL_BASE+len(model)]=model
    image[s.ACT0_BASE:s.ACT0_BASE+len(sample)]=sample
    for name,data in [('imem',image[:s.IMEM_BYTES]),('ram',image)]:
        (w/(name+'.hex')).write_text(''.join(f'{v:08x}\n' for v, in struct.iter_unpack('<I',data)))
    print('firmware image',len(fw),'bytes, expected',scores,flush=True)
    return scores

def prepare(w):
    stage(w,True)
    (w/'rtl/ego1_gemm.v').unlink()
    for f in [*ROOT.glob('rtl/soc/*.v'),ROOT/'rtl/cpu/rv32_core.v',ROOT/'board/ego1_soc.v']:
        shutil.copy(f,w/'rtl')
    shutil.copy(ROOT/'board/soc.tcl',w)
    with (w/'ego1.xdc').open('a') as f:
        f.write('\ncreate_generated_clock -name soc_clk -source [get_ports clk] -divide_by 2 [get_pins divider_buf/O]\n')
    shutil.copy(ROOT/'tests/soc/serial.v',w)
    shutil.copy(ROOT/'tests/soc/run.v',w)
    shutil.copy(ROOT/'tests/soc/dma.v',w)

def simulate(w,scores,board,software=False):
    from infer import plan,verify
    paths=[str(p.relative_to(w)) for p in sorted((w/'rtl').glob('*.v'))]
    flags=['iverilog','-g2005','-Igenerated','-o','sim']
    if board:
        paths.extend(str(p.relative_to(w)) for p in sorted((w/'ip').glob('*.*v')))
        run(flags+['-DBOARD','-DSIMULATION','-s','serial_tb',*paths,'serial.v'],cwd=w,check=True)
        rows=plan()
        (w/'requests.txt').write_text(''.join(f'{len(r)} {r.hex()}\n' for _,r in rows))
    else:
        run(flags+['-s','tb',*paths,'run.v'],cwd=w,check=True)
    name='platform' if board else 'soft' if software else 'hard'
    print('Simulating',name,flush=True)
    path=TARGET/(name+'.log')
    with path.open('wb') as log:
        run(['vvp','-i','sim']+(['+software'] if software else []),cwd=w,stdout=log,check=True,timeout=1200)
    lines=path.read_text().splitlines()
    if board:
        data=bytes.fromhex(''.join(x[3:] for x in lines if x.startswith('RX ')))
        print('PASS platform',verify(rows,data,scores,0),flush=True)
    else:
        values=[int(x.split()[1]) for x in lines if x.startswith('score ')]
        assert scores==values,values
        stats=next(x for x in lines if x.startswith('stats')).split()[1:]
        assert int(stats[0])==scores.index(max(scores))
        assert int(stats[3])==(0 if software else 192064)
        print('PASS',name,stats,flush=True)

def build(w):
    with (TARGET/'build.log').open('wb') as log:
        proc=run([VIVADO,'-mode','batch','-source','soc.tcl','-nojournal','-nolog'],
                 cwd=w,stdout=log,stderr=-2)
    for rpt in w.glob('*.rpt'): shutil.copy(rpt,TARGET)
    proc.check_returncode()
    bit=w/'ego1_soc.bit'
    shutil.copy(bit,TARGET)
    print('PASS',bit.name,hashlib.sha256(bit.read_bytes()).hexdigest())

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--board',action='store_true')
    parser.add_argument('--cpu',action='store_true')
    parser.add_argument('--build',action='store_true')
    args=parser.parse_args()
    TARGET.mkdir(exist_ok=True,parents=True)
    with TemporaryDirectory() as tmp:
        w=Path(tmp)
        prepare(w)
        scores=firmware(w)
        for name in ['fw.elf','fw.bin','imem.hex','ram.hex']:
            shutil.copy(w/name,TARGET)
        run(['iverilog','-g2012','-Igenerated','-o','dma','rtl/copy_dma.v','dma.v'],cwd=w,check=True)
        run(['vvp','dma'],cwd=w,check=True)
        simulate(w,scores,args.board or args.build)
        if args.cpu: simulate(w,scores,False,True)
        if args.build: build(w)
