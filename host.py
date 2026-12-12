"""Plan and check stop-and-wait transactions on the remote board's HEX console."""
import argparse
import json
from pathlib import Path
import struct

from generated import soc as s
from gemm import gemm, shape, binary
from link import encode, decode


def plan(a,b,seq=0):
    m,k = shape(a)
    kb,n = shape(b)
    if kb != k or m*k > s.A_BYTES or k*n > s.B_BYTES or m*n*4 > s.C_BYTES:
        raise ValueError("job does not fit A/B/C or K mismatch")
    if not 0 <= seq < 256:
        raise ValueError("seq must be an octet")
    rows = []

    def add(label, cmd, word=0, expect=0):
        idx = (seq+len(rows)) & 255
        rows.append((label, encode(idx,cmd,word), expect))

    def address(base):
        add('addr',s.CMD_ADDR,base)

    for name,base,matrix in [('A',s.A_BASE,a),('B',s.B_BASE,b)]:
        address(base)
        data = binary(matrix,'b')
        for i in range(0,len(data),4):
            add(name,s.CMD_WRITE,int.from_bytes(data[i:i+4],'little'))
    address(s.REG_M)
    for label,value in zip('MKN',(m,k,n)):
        add(label,s.CMD_WRITE,value)
    address(s.REG_CTRL)
    add('start',s.CMD_WRITE,s.CTRL_START)
    address(s.REG_STATUS)
    add('status',s.CMD_READ,expect=s.STATUS_DONE)
    address(s.REG_ACC_CYCLES)
    add('cycles',s.CMD_READ,expect=None)
    add('macs',s.CMD_READ,expect=m*k*n)
    address(s.C_BASE)
    for row in gemm(a,b):
        for x in row:
            add('C',s.CMD_READ,expect=x & 0xffffffff)
    return rows


def verify(rows, text, n):
    # One HEX line per frame or consecutive non-overlapping HEX pages.
    data = bytes.fromhex(text)
    if len(data) != len(rows)*s.FRAME_BYTES:
        raise ValueError(f'need {len(rows)} frames, got {len(data)} bytes')
    result = []
    stats = {}
    for i,(label,req,expected) in enumerate(rows):
        offset = i*s.FRAME_BYTES
        seq, op, value = decode(data[offset:offset+s.FRAME_BYTES])
        if seq != req[1] or op != s.CMD_ACK or (expected is not None and value != expected):
            raise ValueError(f'frame {i+1} {label}: seq={seq} op={op} value={value}, expected seq={req[1]} ACK {expected}')
        if label == 'C':
            result.append(struct.unpack('<i',struct.pack('<I',value))[0])
        elif label in ('macs','cycles','status'):
            stats[label] = value
    if not stats['cycles']:
        raise ValueError('invalid cycle count')
    stats['C'] = [result[i:i+n] for i in range(0,len(result),n)]
    return stats


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('input',type=Path)
    p.add_argument('--seq',type=int,default=0)
    p.add_argument('--verify',type=Path)
    p.add_argument('--save',type=Path,help='write requests, one per line')
    args = p.parse_args()
    try:
        job = json.loads(args.input.read_text('utf-8-sig'))
        rows = plan(job['A'],job['B'],args.seq)
        if args.save:
            args.save.parent.mkdir(parents=True,exist_ok=True)
            args.save.write_text(''.join(req.hex(' ')+'\n' for _,req,_ in rows),encoding='ascii')
        if args.verify:
            stats = verify(rows,args.verify.read_text('utf-8-sig'),len(job['B'][0]))
            print('PASS',len(rows),'frames',json.dumps(stats))
        elif not args.save:
            for i,(label,req,_) in enumerate(rows):
                print(f'{i+1:4} {label:7} {req.hex(" ")}')
    except (ValueError,TypeError,KeyError,OSError) as e:
        p.error(str(e))
