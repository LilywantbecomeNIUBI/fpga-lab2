"""Stage 3 host. Default output is one request per line for the web HEX console."""
from pathlib import Path
import argparse, json, time
from generated import soc as s
from link import encode,encode_burst,decode,transaction
from cnn.reference import infer,HERE

FIELDS=['RUN_STATUS','RESULT','CPU_CYCLES','ACC_CYCLES','MAC_COUNT','DMA_CYCLES','DMA_WAIT',
        'LAYER1','LAYER2','FC','KERNEL']

def plan(mode=0,seq=0,uploads=(),full=True):
    rows=[]
    def add(key,cmd,arg):
        i=(seq+len(rows))%256
        frame=encode_burst(i,arg) if cmd==s.CMD_BURST else encode(i,cmd,arg)
        rows.append((key,frame))
    for base,data in uploads:
        add('addr',s.CMD_ADDR,base)
        for i in range(0,len(data),128):
            add('data',s.CMD_BURST,data[i:i+128])
    add('run',s.CMD_RUN,mode)
    for key in FIELDS:
        add(key,s.CMD_PEEK,getattr(s,'REG_'+key))
    if full:
        for j in range(10):
            add(str(j),s.CMD_PEEK,s.REG_LOGITS+4*j)
    return rows

def verify(rows,raw,scores,mode):
    if len(raw)!=8*len(rows):
        raise ValueError('incomplete response stream')
    result={}
    for i,(key,frame) in enumerate(rows):
        seq,cmd,v=decode(raw[i*8:i*8+8])
        if seq!=frame[1] or cmd!=s.CMD_ACK:
            raise ValueError((key,seq,cmd,v))
        if key.isdigit():
            if v!=scores[int(key)]&0xffffffff:
                raise ValueError(('logit',key,v))
        elif key in FIELDS:
            result[key]=v
        elif v:
            raise ValueError((key,v))
    if result['RUN_STATUS']!=s.STATUS_DONE or result['RESULT']!=scores.index(max(scores)):
        raise ValueError(result)
    if mode:
        if any(result[k] for k in FIELDS[3:7]) or not result['KERNEL']:
            raise ValueError(result)
    elif (result['MAC_COUNT']!=192064 or not result['ACC_CYCLES'] or
          result['DMA_WAIT']!=5105 or result['DMA_CYCLES']!=10210):
        raise ValueError(result)
    if not all(result[k] for k in FIELDS[7:10]) or sum(result[k] for k in FIELDS[7:10])>result['CPU_CYCLES']:
        raise ValueError(result)
    result['ms']=result['CPU_CYCLES']*1000/s.CORE_HZ
    result['matrix_ms']=result['KERNEL' if mode else 'ACC_CYCLES']*1000/s.CORE_HZ
    return result

def exchange(port,rows):
    """Measure request/ACK transactions, excluding the intentional run delay."""
    replies=bytearray()
    elapsed=0
    for key,frame in rows:
        i,cmd,arg=decode(frame[:8])
        if cmd==s.CMD_BURST:
            arg=frame[8:-1]
        if key=='RUN_STATUS':
            time.sleep(1.1)
        start=time.perf_counter_ns()
        value=transaction(port,i,cmd,arg)
        elapsed+=time.perf_counter_ns()-start
        replies.extend(encode(i,s.CMD_ACK,value))
    return replies,elapsed/1e6

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--seq',type=int,default=0)
    p.add_argument('--cpu',action='store_true')
    p.add_argument('--summary',action='store_true',help='skip logit reads')
    p.add_argument('--image',type=Path,help='784 signed INT8 bytes, HWC')
    p.add_argument('--model',type=Path,help='packed layer data')
    g=p.add_mutually_exclusive_group()
    g.add_argument('--port')
    g.add_argument('--verify',type=Path)
    a=p.parse_args()
    model=(a.model or HERE/'model.bin').read_bytes()
    image=(a.image or HERE/'input.bin').read_bytes()
    if len(image)!=784 or len(model)!=5372:
        p.error('invalid asset length')
    _,scores=infer(model,image)
    uploads=[]
    if a.model: uploads.append((s.MODEL_BASE,model))
    if a.image: uploads.append((s.ACT0_BASE,image))
    rows=plan(int(a.cpu),a.seq,uploads,not a.summary)
    if a.port:
        import serial
        with serial.Serial(a.port,s.UART_BAUD,timeout=s.TIMEOUT_MS/1000) as port:
            replies,uart_ms=exchange(port,rows)
    elif a.verify:
        replies=bytes.fromhex(a.verify.read_text('utf-8-sig'))
    else:
        for _,req in rows: print(req.hex(' '))
        raise SystemExit
    result=verify(rows,replies,scores,a.cpu)
    if a.port:
        result['uart_roundtrip_ms']=uart_ms
    print(json.dumps(result))
