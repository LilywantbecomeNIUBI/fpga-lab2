"""Signed INT8 x INT8 -> INT32 golden model. No dependency on RTL tiling."""
from pathlib import Path
import argparse
import json
import struct

from generated import soc


def shape(matrix):
    if not isinstance(matrix, (list, tuple)) or not matrix:
        raise ValueError("expected a nonempty matrix")
    width = None
    for row in matrix:
        if not isinstance(row, (list, tuple)) or not row:
            raise ValueError("expected a nonempty row")
        if width is not None and len(row) != width:
            raise ValueError("ragged matrix")
        width = len(row)
        if any(type(x) is not int or not -128 <= x <= 127 for x in row):
            raise ValueError("INT8 integer required (-128..127)")
    return len(matrix), width


def signed32(x):
    return (x + 2**31) % 2**32 - 2**31


def gemm(a, b):
    _, k = shape(a)
    kb, _ = shape(b)
    if k != kb:
        raise ValueError("A columns must match B rows")
    # Modular addition is associative. Narrowing once equals wrapping every MAC.
    columns = list(zip(*b))
    return [[signed32(sum(x*y for x, y in zip(row, col))) for col in columns]
            for row in a]


def binary(matrix, fmt):
    return b''.join(struct.pack('<' + fmt, value) for row in matrix for value in row)


def export(a, b, directory):
    m, k = shape(a)
    kb, n = shape(b)
    if k != kb or m*k > soc.A_BYTES or k*n > soc.B_BYTES or 4*m*n > soc.C_BYTES:
        raise ValueError("incompatible or too large for a single hardware job")
    c = gemm(a, b)
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    for name, data, fmt in [('A', a, 'b'), ('B', b, 'b'), ('C', c, 'i')]:
        raw = binary(data, fmt)
        width = struct.calcsize('<' + fmt)
        (directory / (name + '.bin')).write_bytes(raw)
        # $readmemh consumes one two's complement element per line.
        (directory / (name + '.mem')).write_bytes(''.join(
            raw[i:i+width][::-1].hex() + '\n' for i in range(0, len(raw), width)
        ).encode('ascii'))
    (directory / 'dims.mem').write_bytes(f'{m:08x}\n{k:08x}\n{n:08x}\n'.encode('ascii'))
    return c


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('input', type=Path)
    p.add_argument('--out', type=Path, help='export one hardware job')
    args = p.parse_args()
    try:
        data = json.loads(args.input.read_text('utf-8-sig'))
        a, b = data['A'], data['B']
        print(json.dumps(export(a, b, args.out) if args.out else gemm(a, b)))
    except (OSError, KeyError, TypeError, ValueError) as e:
        p.error(str(e))
