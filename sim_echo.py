"""Simulate lab 1 without touching its sources or running Vivado."""
from pathlib import Path
from shutil import copyfile
from subprocess import run
from tempfile import TemporaryDirectory

from gen import ROOT, generate
from uart import PROBE


def simulate():
    generate(check=True)
    lab = ROOT.parent / '实验一' / '工程' / 'EGO1_UART回显'
    sources = [lab / 'ego1_led.v', ROOT / 'tests/echo_tb.sv',
               *sorted((lab / 'source/ip/src').glob('*.*v'))]
    # Use short ASCII filenames for Windows Icarus.
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        for src in sources + [ROOT / 'generated/soc.vh']:
            copyfile(src, work / src.name)
        (work / 'probe.mem').write_text(PROBE.hex('\n'), encoding='ascii')
        run(['iverilog', '-g2005', '-s', 'echo_tb', '-o', 'echo.vvp',
             *(p.name for p in sources)], cwd=tmp, check=True)
        run(['vvp', 'echo.vvp'], cwd=tmp, check=True, timeout=120)


if __name__ == '__main__':
    simulate()

