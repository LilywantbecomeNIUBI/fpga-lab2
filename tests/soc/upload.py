"""Reload MODEL and a different input using actual UART bit transitions."""
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import run
import sys, shutil
sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
from soc import prepare, firmware, TARGET, ROOT, s, infer
from infer import plan,verify
from link import encode

if __name__=='__main__':
    TARGET.mkdir(exist_ok=True,parents=True)
    with TemporaryDirectory() as tmp:
        w=Path(tmp)
        prepare(w)
        firmware(w)
        model=(ROOT/'cnn/model.bin').read_bytes()
        image=(ROOT/'cnn/second.bin').read_bytes()
        # Poison both regions before first fetch to detect missing uploads.
        (w/'ram.hex').write_text('00000000\n'*16384)
        rows=plan(0,249,[(s.MODEL_BASE,model),(s.ACT0_BASE,image)])
        probes=[
            (encode(245,s.CMD_ADDR,s.ACT0_BASE+784),s.NAK_ADDR),
            (encode(246,s.CMD_RUN,2),s.NAK_INVALID),
            (encode(247,s.CMD_PEEK,0),s.NAK_ADDR)]
        reqs=[r for r,_ in probes]+[r for _,r in rows]
        (w/'requests.txt').write_text(''.join(f'{len(r)} {r.hex()}\n' for r in reqs))
        run(['iverilog','-g2005','-Igenerated','-o','sim','-s','serial_tb',
             *sorted(str(p.relative_to(w)) for p in (w/'rtl').glob('*.v')),'serial.v'],cwd=w,check=True)
        with (TARGET/'upload.log').open('wb') as log:
            run(['vvp','-i','sim'],cwd=w,stdout=log,check=True,timeout=900)
        ans=[bytes.fromhex(x[3:]) for x in (TARGET/'upload.log').read_text().splitlines() if x.startswith('RX ')]
        assert ans[:3]==[encode(r[1],s.CMD_NAK,n) for r,n in probes]
        result=verify(rows,b''.join(ans[3:]),infer(model,image)[1],0)
        assert result['RESULT']==2
        print('PASS upload',result)
