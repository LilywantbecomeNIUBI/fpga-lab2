"""Isolated experiment. --all covers all 2**24 triples, --synth checks DSP count."""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT))
from integrate import OUT, VIVADO

if __name__=='__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--all',action='store_true')
    parser.add_argument('--synth',action='store_true')
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        for src in ['rtl/packed_mul.v','tests/packing/tb.v']:
            shutil.copy(ROOT/src,tmp)
        subprocess.run(['iverilog','-g2005','-o','sim','packed_mul.v','tb.v'],cwd=tmp,check=True)
        subprocess.run(['vvp','sim']+(['+all'] if args.all else []),cwd=tmp,check=True)
        if args.synth:
            OUT.mkdir(exist_ok=True)
            Path(tmp,'check.tcl').write_text('''read_verilog packed_mul.v
synth_design -mode out_of_context -top packed_mul -part xc7a35tcsg324-1
report_utilization -file packed.rpt
if {[llength [get_cells -hier -filter {REF_NAME == DSP48E1}]] != 1} {error "expected one DSP"}
''')
            with (OUT/'packed.log').open('wb') as log:
                subprocess.run([str(VIVADO),'-mode','batch','-source','check.tcl','-nojournal','-nolog'],
                               cwd=tmp,stdout=log,stderr=subprocess.STDOUT,check=True)
            shutil.copy(Path(tmp,'packed.rpt'),OUT)
