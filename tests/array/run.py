"""Run from the lab 2 directory: python tests/array/run.py"""
import argparse
import json
from pathlib import Path
from random import Random
from subprocess import run
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from gemm import gemm, shape
from gen import generate


def cases(count):
    rng = Random(20261213)
    sample = json.loads((ROOT / "examples/os4.json").read_text("utf8"))
    yield sample["A"], sample["B"]
    dims = [(8,8,8), (1,1,1), (3,17,5), (9,9,7), (4,128,1),
            (16,256,16), (1,4096,1), (1,4,1024), (1024,4,1), (32,128,32)]
    dims += [(rng.randint(1,13), rng.randint(1,27), rng.randint(1,13)) for _ in range(count)]
    for m,k,n in dims:
        def matrix(rows,cols):
            return [[rng.randint(-128,127) for _ in range(cols)] for _ in range(rows)]
        yield matrix(m,k), matrix(k,n)
    for r in (-128,127,0):
        yield [[-128]*4096], [[r]]*4096


def vectors(count):
    for a,b in cases(count):
        m,k = shape(a)
        _,n = shape(b)
        yield f"{m:x} {k:x} {n:x} 1\n" + "".join(
            f"{x & mask:x}\n" for matrix,mask in ((a,255), (b,255), (gemm(a,b),0xffffffff))
            for row in matrix for x in row)
    # Zero, single-window overflow and invalid upper bits.
    for m,k,n in ((0,1,1),(1,0,1),(1,1,0),(1,4097,1),(2,2049,1),(1,2049,2),
                  (33,1,32),(0x80000001,1,1),(1,0xffffffff,1),(1,1,65537)):
        yield f"{m:x} {k:x} {n:x} 0\n"
    # Recovery on the next valid START.
    yield "1 1 1 1\n80 7f ffffc080\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--random", type=int, default=48)
    parser.add_argument("--side", type=int, choices=(2,4,8))
    parser.add_argument('--packed',action='store_true')
    args = parser.parse_args()
    generate(check=True)
    with TemporaryDirectory() as directory:
        tmp = Path(directory)
        jobs = list(vectors(args.random))
        (tmp / "vectors.txt").write_text(f"{len(jobs)}\n" + "".join(jobs),encoding="ascii")
        source = [str(p.relative_to(ROOT)) for p in sorted((ROOT / "rtl/array").glob("*.v"))]
        run(["iverilog", "-g2005", "-s", "tb_pe", "-o", str(tmp / "pe.vvp"),
             "rtl/array/os_pe.v", "tests/array/tb_pe.v"], cwd=ROOT,check=True)
        run(["vvp", "pe.vvp"], cwd=tmp, check=True,timeout=30)
        params = [] if args.side is None else [f"-Ptb.SIDE={args.side}"]
        if args.packed:
            params.append('-Ptb.PACKED=1')
            source.append('rtl/packed_mul.v')
        run(["iverilog", "-g2005", "-Igenerated", "-s", "tb", *params, "-o",
             str(tmp / "sim.vvp"), *source, "tests/array/tb.v"], cwd=ROOT,check=True)
        run(["vvp", "sim.vvp"],cwd=tmp, check=True,timeout=150)


if __name__ == "__main__":
    main()
