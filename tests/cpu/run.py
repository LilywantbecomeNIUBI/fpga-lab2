"""Independent CPU tests. No connection to the accelerator or the EV board."""
import argparse
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def execute(args, cwd):
    proc = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          encoding='utf8', errors='replace', timeout=120)
    if proc.returncode:
        raise RuntimeError(proc.stdout[-1400:] or str(args))
    return proc.stdout


SYNC = os.environ.get("SYNC_IMEM","1") == "1"

def compile_sim(work,custom=0):
    shutil.copyfile(ROOT / 'rtl/cpu/rv32_core.v', work / 'rv32_core.v')
    shutil.copyfile(HERE / 'tb_cpu.sv', work / 'tb_cpu.sv')
    execute(['iverilog','-g2012','-s','tb_cpu',f'-Ptb_cpu.CUSTOM={custom}',f'-Ptb_cpu.SYNC={int(SYNC)}','-o','cpu.vvp','rv32_core.v','tb_cpu.sv'], work)


def assemble(src, work, zig, isa):
    command = [zig, 'cc', '-target', 'riscv32-freestanding',
               '-mcpu=generic_rv32+m+zicsr+zifencei', '-nostdlib', '-fno-pic',
               '-I', HERE, '-I', isa/'macros/scalar', '-Wl,-T,' + str(HERE/'layout.ld'),
               src, '-o', 'program.elf']
    execute(command, work)
    execute([zig,'objcopy','-O','binary','program.elf','program.bin'], work)
    raw = (work/'program.bin').read_bytes()
    return [word for word, in struct.iter_unpack('<I',raw + bytes(-len(raw)%4))]


def simulate(work, program, *options):
    if not 0 < len(program) <= 16384:
        raise ValueError('test memory size')
    (work/'program.hex').write_text(''.join(f'{x:08x}\n' for x in program), encoding='ascii')
    log = execute(['vvp','cpu.vvp',f'+words={len(program)}',*options, *(['+sync_imem'] if SYNC else [])], work)
    if 'PASS cycles=' not in log:
        raise RuntimeError(log)
    return log


def run_all(args):
    isa = args.tests.resolve()/'isa'
    cases = [HERE/'trap.S']
    if args.upstream:
        if not (isa/'rv32ui/add.S').is_file():
            raise SystemExit('missing upstream checkout, see tests/cpu/README.md')
        cases += sorted(s for s in (isa/'rv32ui').glob('*.S') if s.name!='ma_data.S')
        cases += sorted((isa/'rv32um').glob('mul*.S'))
        if len(cases)!=47:
            raise SystemExit("unexpected riscv-tests list, use the pinned revision in README.md")
    zig = args.zig.resolve()
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        compile_sim(work)

        def case(src):
            folder = work/src.stem
            folder.mkdir()
            shutil.copyfile(work/'cpu.vvp',folder/'cpu.vvp')
            flags = ['+traps'] if src.stem=='trap' else []
            try:
                program = assemble(src,folder,zig,isa)
                simulate(folder,program,'+fast',*flags)
                slow = simulate(folder,program,*flags)
                return True, f'{src.stem:12} fast+wait {slow.splitlines()[0]}'
            except (RuntimeError,OSError) as e:
                return False, f'{src.stem} failed: {e}'

        with ThreadPoolExecutor(max_workers=3) as pool:
            for ok, log in pool.map(case,cases):
                print(log, flush=True)
                if not ok:
                    failures.append(log.split()[0])
    print(f'{len(cases)-len(failures)}/{len(cases)} programs, two wait profiles')
    if failures:
        raise SystemExit('FAILED: ' + ', '.join(failures))


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--upstream', action='store_true')
    parser.add_argument('--tests', type=Path, default=ROOT/'out/riscv-tests')
    parser.add_argument('--zig', type=Path, default=ROOT/'.venv/Lib/site-packages/ziglang/zig.exe')
    run_all(parser.parse_args())
