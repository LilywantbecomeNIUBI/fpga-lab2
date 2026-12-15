"""ANSI console for verified board captures or a directly connected UART."""
import argparse
import sys
from pathlib import Path
from infer import plan,verify,exchange,s,HERE,infer

EXAMPLES=Path(__file__).resolve().parent/'examples'
FASHION=['T-shirt/top','Trouser','Pullover','Dress','Coat','Sandal','Shirt','Sneaker','Bag','Ankle boot']

def report(cpu,fashion,port=None,seq=None,progress=None):
    folder=HERE/'fashion' if fashion else HERE
    scores=infer((folder/'model.bin').read_bytes(),(folder/'input.bin').read_bytes())[1]
    rows=plan(int(cpu),32*cpu if seq is None else seq,pmu=fashion or port is not None)
    if port is None:
        stem=('fashion_cpu' if cpu else 'fashion') if fashion else ('cpu' if cpu else 'soc')
        raw=bytes.fromhex((EXAMPLES/f'ego1_{stem}.hex').read_text('ascii'))
    else:
        raw,elapsed=exchange(port,rows,progress)
    result=verify(rows,raw,scores,cpu)
    if port is not None:
        result['uart_roundtrip_ms']=elapsed
    return result,scores

def render(result,scores,cpu,fashion,live=False,color=False):
    def tint(code,x):
        return f'\033[{code}m{x}\033[0m' if color else str(x)
    def bar(frac):
        length=round(frac*28)
        return tint('36','#'*length)+'-'*(28-length)
    side=result.get('CONFIG',s.PE_SIDE)&255
    hz=s.CLK_HZ if result.get('CONFIG',0)&2048 else s.CORE_HZ
    name='Fashion-MNIST' if fashion else 'MNIST'
    pred=result['RESULT']
    label=FASHION[pred] if fashion else str(pred)
    lines=[tint('1;36',f'EGO1  /  {name}  /  '+('UART' if live else 'board replay')),
           '  RV32I + Zmmul   '+('CPU only' if cpu else f'OS {side}x{side}')+f'   {hz/1e6:g} MHz',
           tint('1;32',f'  DONE   {pred}  {label}     {result["ms"]:.5f} ms'),
           '  CRC + 10 signed scores verified     '+str(result['CPU_CYCLES'])+' cycles','']
    for key in ('LAYER1','LAYER2','FC'):
        frac=result[key]/result['CPU_CYCLES']
        lines.append(f'  {key:<7} {bar(frac)} {frac:6.2%} {result[key]:8} cycles')
    lines+=['',f"  Matrix   {result['matrix_ms']:.5f} ms    active MACs {result['MAC_COUNT']:,}",
            f"  DMA      {result['DMA_CYCLES']:,} cycles    read wait {result['DMA_WAIT']:,}"]
    if 'OVERLAP' in result:
        lines+=[f"  Overlap  {result['OVERLAP']:,} cycles    MAX4 {result['MAX4_COUNT']:,}",
                f"  Memory   {result['MEM_OPS']:,} data accesses    wait {result['MEM_WAIT']:,} cycles"]
    if not cpu:
        util=result['MAC_COUNT']/(side*side*result['ACC_CYCLES'])
        lines.append(f'  PE use   {bar(util)} {util:.2%}')
    if live:
        lines.append(f"  UART     {result['uart_roundtrip_ms']:.2f} ms in transactions")
    lines.append('  Scores   '+' '.join(str(x) for x in scores))
    return '\n'.join(lines)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port',help='phase 4 application UART, preloaded model and image')
    parser.add_argument('--mnist',action='store_true',help='default is Fashion-MNIST')
    parser.add_argument('--cpu',action='store_true')
    parser.add_argument('--interactive',action='store_true')
    args=parser.parse_args()
    cpu,fashion=args.cpu,not args.mnist
    color=sys.stdout.isatty()
    port=None
    if args.port:
        import serial
        port=serial.Serial(args.port,s.UART_BAUD,timeout=s.TIMEOUT_MS/1000)
    def progress(pos,total,key,v):
        print(f'\r  UART {pos:2}/{total}   {key:12} {v:10}  ',end='',flush=True)
    seq=0
    try:
        while True:
            if color: print('\033[2J\033[H',end='')
            result,scores=report(cpu,fashion,port,seq if port else None,progress)
            if port: print()
            print(render(result,scores,cpu,fashion,bool(port),color))
            seq=(seq+32)%256
            if not args.interactive: break
            cmd=input('[Enter] refresh   [c] CPU/OS   '+('' if port else '[m] model   ')+'[q] quit > ').lower()
            if cmd=='q': break
            if cmd=='c': cpu=not cpu
            if cmd=='m' and not port: fashion=not fashion
    finally:
        if port: port.close()

if __name__=='__main__':
    main()
