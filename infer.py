"""CNN inference host. Default output is one request per line for the web HEX console."""
from pathlib import Path
import argparse, json, time
from generated import soc as s
from link import encode,encode_burst,decode,transaction
from cnn.reference import infer,HERE

FIELDS=['RUN_STATUS','RESULT','CPU_CYCLES','ACC_CYCLES','MAC_COUNT','DMA_CYCLES','DMA_WAIT',
        'LAYER1','LAYER2','FC','KERNEL']

PMU=['CONFIG','OVERLAP','MEM_OPS','MEM_WAIT','MAX4_COUNT']

def plan(mode=0,seq=0,uploads=(),full=True,pmu=False):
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
    for key in FIELDS+(PMU if pmu else []):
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
        elif key in FIELDS+PMU:
            result[key]=v
        elif v:
            raise ValueError((key,v))
    if result['RUN_STATUS']!=s.STATUS_DONE or result['RESULT']!=scores.index(max(scores)):
        raise ValueError(result)
    config=result.get('CONFIG',0)
    stream=bool(config&1024)
    if mode:
        if any(result[k] for k in FIELDS[3:7]) or not result['KERNEL']:
            raise ValueError(result)
    elif (result['MAC_COUNT']!=192064 or not result['ACC_CYCLES'] or
          (result['DMA_WAIT'],result['DMA_CYCLES']) !=
          ((6026,11131) if stream else (5105,10210))):
        raise ValueError(result)
    if not all(result[k] for k in FIELDS[7:10]) or sum(result[k] for k in FIELDS[7:10])>result['CPU_CYCLES']:
        raise ValueError(result)
    hz=s.CLK_HZ if config&2048 else s.CORE_HZ
    result['ms']=result['CPU_CYCLES']*1000/hz
    result['matrix_ms']=result['KERNEL' if mode else 'ACC_CYCLES']*1000/hz
    if 'CONFIG' in result:
        side=config&255
        optimized=bool(config&512) and not mode
        if side not in (4,8) or config>>12 or (stream and not config&512) or not result['MEM_OPS'] or not result['MEM_WAIT']:
            raise ValueError(result)
        if result['MAX4_COUNT']!=(1314 if optimized and not stream else 0) or bool(result['OVERLAP'])!=optimized:
            raise ValueError(result)
        if result['OVERLAP']>min(result['DMA_CYCLES'],result['ACC_CYCLES']):
            raise ValueError(result)
        slots=side*side*result['ACC_CYCLES']
        if slots<result['MAC_COUNT'] or result['ACC_CYCLES']>result['CPU_CYCLES']:
            raise ValueError(result)
        result['idle_pe_cycles']=slots-result['MAC_COUNT']
        result['utilization_pct']=round(100*result['MAC_COUNT']/slots,2) if slots else 0
    return result

def exchange(port,rows,progress=None):
    """Measure request/ACK transactions, excluding the intentional run delay."""
    replies=bytearray()
    elapsed=0
    for pos,(key,frame) in enumerate(rows,1):
        i,cmd,arg=decode(frame[:8])
        if cmd==s.CMD_BURST:
            arg=frame[8:-1]
        if key=='RUN_STATUS':
            time.sleep(1.1)
        start=time.perf_counter_ns()
        value=transaction(port,i,cmd,arg)
        elapsed+=time.perf_counter_ns()-start
        replies.extend(encode(i,s.CMD_ACK,value))
        if progress:
            progress(pos,len(rows),key,value)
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
    p.add_argument('--pmu',action='store_true',help='phase 4 extended counters')
    p.add_argument('--fashion',action='store_true',help='use preloaded Fashion-MNIST assets')
    a=p.parse_args()
    assets=HERE/'fashion' if a.fashion else HERE
    model=(a.model or assets/'model.bin').read_bytes()
    image=(a.image or assets/'input.bin').read_bytes()
    if len(image)!=784 or len(model)!=5372:
        p.error('invalid asset length')
    _,scores=infer(model,image)
    uploads=[]
    if a.model: uploads.append((s.MODEL_BASE,model))
    if a.image: uploads.append((s.ACT0_BASE,image))
    rows=plan(int(a.cpu),a.seq,uploads,not a.summary,a.pmu or bool(a.port))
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
