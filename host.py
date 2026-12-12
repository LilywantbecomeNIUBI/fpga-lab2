"""Plan and check stop-and-wait transactions on the remote board's HEX console."""
import argparse
import json
from pathlib import Path
import struct

from generated import soc as s
from gemm import gemm, shape, binary
from link import encode, decode, encode_burst


def plan(a,b,seq=0,burst=False,k_chunk=None):
    m,k = shape(a)
    kb,n = shape(b)
    if k_chunk is None:
        k_chunk = k
    if type(k_chunk) is not int or k_chunk < 1:
        raise ValueError('K chunk must be positive')
    if k_chunk < k and max(m,n) > s.PE_SIDE:
        raise ValueError('ACCUM needs a single output tile')
    depth = min(k_chunk,k)
    if kb != k or m*depth > s.A_BYTES or depth*n > s.B_BYTES or m*n*4 > s.C_BYTES:
        raise ValueError("job does not fit A/B/C or K mismatch")
    if not 0 <= seq < 256:
        raise ValueError("seq must be an octet")
    rows = []

    def add(label, cmd, word=0, expect=0):
        idx = (seq+len(rows)) & 255
        rows.append((label, encode(idx,cmd,word), expect))

    def address(base):
        add('addr',s.CMD_ADDR,base)

    for start in range(0,k,k_chunk):
        stop = min(start+k_chunk,k)
        left = [row[start:stop] for row in a]
        right = b[start:stop]
        for name,base,matrix in [('A',s.A_BASE,left),('B',s.B_BASE,right)]:
            address(base)
            data = binary(matrix,'b')
            if burst:
                size = 4*s.BURST_WORDS
                for i in range(0,len(data),size):
                    chunk = data[i:i+size]
                    req = encode_burst((seq+len(rows)) & 255, chunk + bytes(-len(chunk)%4))
                    rows.append((name,req,0))
            else:
                for i in range(0,len(data),4):
                    add(name,s.CMD_WRITE,int.from_bytes(data[i:i+4],'little'))
        address(s.REG_M)
        for label,value in zip('MKN',(m,stop-start,n)):
            add(label,s.CMD_WRITE,value)
        address(s.REG_CTRL)
        add('start',s.CMD_WRITE,s.CTRL_START | (s.CTRL_ACCUM if start else 0))
        address(s.REG_STATUS)
        add('status',s.CMD_READ,expect=s.STATUS_DONE)
        address(s.REG_ACC_CYCLES)
        add('cycles',s.CMD_READ,expect=None)
        add('macs',s.CMD_READ,expect=m*(stop-start)*n)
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
            if label == 'cycles' and value == 0:
                raise ValueError('zero cycle count')
            stats[label] = value if label=='status' else stats.get(label,0)+value
    if not stats['cycles']:
        raise ValueError('invalid cycle count')
    stats['C'] = [result[i:i+n] for i in range(0,len(result),n)]
    return stats


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('input',type=Path)
    p.add_argument('--k-chunk',type=int,help='split K for a single output tile')
    p.add_argument('--burst',action='store_true',help='group operand writes into up to 32 words')
    p.add_argument('--seq',type=int,default=0)
    p.add_argument('--verify',type=Path)
    p.add_argument('--save',type=Path,help='write requests, one per line')
    args = p.parse_args()
    try:
        job = json.loads(args.input.read_text('utf-8-sig'))
        rows = plan(job['A'],job['B'],args.seq,args.burst,args.k_chunk)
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
