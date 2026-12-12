"""Compile a separate RV32 image and run the real CPU, DMA and packed array."""
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import run
import argparse,sys,shutil
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from soc import ROOT,OUT,prepare,firmware
from tiny.reference import samples,inference,HERE,tokens,LABELS

if __name__=='__main__':
    p=argparse.ArgumentParser()
    g=p.add_mutually_exclusive_group()
    g.add_argument('--all',action='store_true')
    g.add_argument('--command',type=tokens)
    a=p.parse_args()
    model=(HERE/'model.bin').read_bytes()
    cases=list(samples(True))
    if a.command:
        cases=[(a.command,None)]
    elif not a.all:
        cases=[next(c for c in cases if c[1]==label) for label in range(4)]
    rows=[]
    for ids,label in cases:
        scores=inference(model,ids)
        pred=scores.index(max(scores))
        if label is not None:
            assert pred==label
        rows.append(ids[::-1].hex()+' '+' '.join(map(str,[pred]+scores)))
    target=OUT/('tiny' if a.all else 'tiny_demo')
    target.mkdir(exist_ok=True,parents=True)
    with TemporaryDirectory() as tmp:
        w=Path(tmp)
        prepare(w)
        firmware(w,HERE,text=True)
        for name in ['fw.elf','fw.bin','imem.hex','ram.hex']:
            shutil.copy(w/name,target)
        (w/'cases.txt').write_text(str(len(rows))+'\n'+'\n'.join(rows)+'\n')
        shutil.copy(ROOT/'tests/soc/tiny.v',w)
        run(['iverilog','-g2005','-Igenerated','-s','tiny_tb','-o','sim',
             *sorted(str(f.relative_to(w)) for f in (w/'rtl').glob('*.v')),'tiny.v'],cwd=w,check=True)
        with (target/'run.log').open('wb') as log:
            run(['vvp','-i','sim'],cwd=w,stdout=log,check=True,timeout=1800)
        lines=(target/'run.log').read_text().splitlines()
        assert sum(x.startswith('PASS ') for x in lines)==len(rows)
        print(*lines[:4],sep='\n')
        print('PASS Tiny-Transformer',len(rows),'cases')
        if a.command:
            print('RTL prediction',LABELS[pred],scores)
