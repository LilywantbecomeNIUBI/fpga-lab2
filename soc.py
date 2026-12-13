"""CNN firmware, RTL regression and EGO1 implementation for phases 3 and 4."""
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import run
import shutil, argparse, struct, hashlib
from integrate import ROOT, OUT, VIVADO, stage
from generated import soc as s
from cnn.reference import infer

TARGET=OUT/'soc'
ZIG=ROOT/'.venv/Lib/site-packages/ziglang/zig.exe'

def firmware(w,assets=ROOT/'cnn',fast=False,text=False,stream=False):
    for f in ['firmware/infer.c','firmware/start.S','firmware/soc.ld','generated/soc.h']:
        shutil.copy(ROOT/f,w)
    if text:
        from tiny.reference import inference
        shutil.copy(ROOT/'firmware/tiny.c',w/'infer.c')
    run([ZIG,'cc',*(['-DSTREAM'] if stream else []),*(['-DFAST'] if fast else []),'-target','riscv32-freestanding','-mcpu=generic_rv32+m',
         '-O2','-fwrapv','-ffreestanding','-fno-pic','-fno-jump-tables','-nostdlib',
         '-Wl,-T,soc.ld','start.S','infer.c','-o','fw.elf'],cwd=w,check=True)
    run([ZIG,'objcopy','-O','binary','fw.elf','fw.bin'],cwd=w,check=True)
    fw=(w/'fw.bin').read_bytes()
    assert len(fw)<=0x7000
    image=bytearray(65536)
    image[:len(fw)]=fw
    model=(assets/'model.bin').read_bytes()
    sample=(assets/'input.bin').read_bytes()
    if text:
        scores=inference(model,sample)
    else:
        stages,scores=infer(model,sample)
        if stream:
            (w/'pool.hex').write_text(''.join(f'{v:08x}\n' for v, in struct.iter_unpack('<I',b''.join(stages))))
    image[s.MODEL_BASE:s.MODEL_BASE+len(model)]=model
    image[s.ACT0_BASE:s.ACT0_BASE+len(sample)]=sample
    for name,data in [('imem',image[:s.IMEM_BYTES]),('ram',image)]:
        (w/(name+'.hex')).write_text(''.join(f'{v:08x}\n' for v, in struct.iter_unpack('<I',data)))
    print('firmware image',len(fw),'bytes, expected',scores,flush=True)
    return scores

def prepare(w,panel=False,stream=False,mhz100=False):
    stage(w,True)
    (w/'rtl/ego1_gemm.v').unlink()
    for f in [*ROOT.glob('rtl/soc/*.v'),ROOT/'rtl/packed_mul.v',ROOT/'rtl/cpu/rv32_core.v',ROOT/'board/ego1_soc.v']:
        shutil.copy(f,w/'rtl')
    if panel:
        shutil.copy(ROOT/'board/soc_panel.v',w/'rtl')
        with (w/'generated/soc.vh').open('a') as f:
            f.write('\n`define SOC_PANEL\n')
    shutil.copy(ROOT/'board/soc.tcl',w)
    header=w/'generated/soc.vh'
    if stream:
        with header.open('a') as f: f.write('\n`define SOC_STREAM\n')
    if mhz100:
        with header.open('a') as f:
            f.write('\n`define SOC_100\n`undef SOC_CORE_HZ\n`define SOC_CORE_HZ `SOC_CLK_HZ\n')
    else:
        with (w/'ego1.xdc').open('a') as f:
            f.write('\ncreate_generated_clock -name soc_clk -source [get_ports clk] -divide_by 2 [get_pins divider_buf/O]\n')
    shutil.copy(ROOT/'tests/soc/serial.v',w)
    shutil.copy(ROOT/'tests/soc/run.v',w)
    shutil.copy(ROOT/'tests/soc/dma.v',w)

def simulate(w,scores,board,software=False,side=4,packed=False,fast=False):
    from infer import plan,verify
    paths=[str(p.relative_to(w)) for p in sorted((w/'rtl').glob('*.v'))]
    flags=['iverilog','-g2005','-Igenerated','-o','sim']
    top='serial_tb' if board else 'tb'
    flags+=[f'-P{top}.SIDE={side}',f'-P{top}.PACKED={int(packed)}',f'-P{top}.FAST={int(fast)}']
    if board:
        paths.extend(str(p.relative_to(w)) for p in sorted((w/'ip').glob('*.*v')))
        run(flags+['-DBOARD','-DSIMULATION','-s','serial_tb',*paths,'serial.v'],cwd=w,check=True)
        rows=plan(pmu=True)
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
        result=verify(rows,data,scores,0)
        header=(w/'generated/soc.vh').read_text()
        expected=side | (packed<<8) | (fast<<9)
        expected |= ('SOC_STREAM' in header)<<10 | ('SOC_100' in header)<<11
        assert result['CONFIG']==expected,result
        print('PASS platform',result,flush=True)
    else:
        values=[int(x.split()[1]) for x in lines if x.startswith('score ')]
        assert scores==values,values
        stats=next(x for x in lines if x.startswith('stats')).split()[1:]
        assert int(stats[0])==scores.index(max(scores))
        assert int(stats[3])==(0 if software else 192064)
        print('PASS',name,stats,flush=True)

def build(w,side,packed,fast):
    with (TARGET/'build.log').open('wb') as log:
        proc=run([VIVADO,'-mode','batch','-source','soc.tcl','-nojournal','-nolog','-tclargs',f'SIDE={side} PACKED={int(packed)} FAST={int(fast)}'],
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
    parser.add_argument('--side',type=int,choices=[4,8],default=s.PE_SIDE)
    parser.add_argument('--packed',action='store_true')
    parser.add_argument('--fashion',action='store_true')
    parser.add_argument('--fast',action='store_true',help='ping-pong DMA and SIMD max pooling')
    parser.add_argument('--panel',action='store_true',help='add course buttons, keypad and 7-segment display')
    parser.add_argument('--stream',action='store_true',help='3x3 window DMA and fused ACT writeback (implies --fast)')
    parser.add_argument('--mhz100',action='store_true',help='clock the SoC directly from the EGO1 oscillator')
    args=parser.parse_args()
    if args.stream: args.fast=True
    if args.panel:
        args.board=True
    assets=ROOT/'cnn'
    if args.fashion: assets=assets/'fashion'
    if args.side!=s.PE_SIDE or args.packed or args.fashion or args.fast or args.panel:
        name=f'soc{args.side}'+('_packed' if args.packed else '')+('_fast' if args.fast else '')+('_fashion' if args.fashion else '')
        TARGET=OUT/(name+('_panel' if args.panel else ''))
    TARGET=TARGET.with_name(TARGET.name+('_stream' if args.stream else '')+('_100' if args.mhz100 else ''))
    print('target',TARGET,flush=True)
    TARGET.mkdir(exist_ok=True,parents=True)
    with TemporaryDirectory() as tmp:
        w=Path(tmp)
        prepare(w,args.panel,args.stream,args.mhz100)
        scores=firmware(w,assets,args.fast,stream=args.stream)
        for name in ['fw.elf','fw.bin','imem.hex','ram.hex']+(['pool.hex'] if args.stream else []):
            shutil.copy(w/name,TARGET)
        run(['iverilog','-g2012','-Igenerated','-o','dma','rtl/copy_dma.v','dma.v'],cwd=w,check=True)
        run(['vvp','dma'],cwd=w,check=True)
        if args.stream:
            shutil.copy(ROOT/'tests/soc/stream.v',w)
            run(['iverilog','-g2005','-s','stream_tb','-o','stream','rtl/windows.v',
                 'rtl/ppu.v','stream.v'],cwd=w,check=True)
            run(['vvp','stream'],cwd=w,check=True)
        simulate(w,scores,args.board or args.build,False,args.side,args.packed,args.fast)
        if args.cpu: simulate(w,scores,False,True,args.side,args.packed,args.fast)
        if args.build: build(w,args.side,args.packed,args.fast)
