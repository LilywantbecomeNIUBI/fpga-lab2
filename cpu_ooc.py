"""Independent out-of-context characterization only. No bitstream or CPU integration."""
from integrate import ROOT, OUT, VIVADO
import shutil
import subprocess
from tempfile import TemporaryDirectory
from pathlib import Path
import sys

if __name__ == '__main__':
    target = OUT/'cpu_ooc'
    target.mkdir(exist_ok=True)
    with TemporaryDirectory() as tmp:
        for src in ('rtl/cpu/rv32_core.v','board/cpu.tcl'):
            shutil.copy(ROOT/src,tmp)
        with (target/'build.log').open('wb') as log:
            subprocess.run([sys.argv[1] if len(sys.argv)>1 else str(VIVADO),'-mode','batch',
                            '-source','cpu.tcl','-nojournal','-nolog'],cwd=tmp,
                           stdout=log,stderr=subprocess.STDOUT,check=True)
        for rpt in Path(tmp).glob('*.rpt'):
            shutil.copy(rpt,target)
        print('Reports:',target)
