"""Independent integer reference, HWC activations and K x N weights."""
from pathlib import Path
import struct
HERE=Path(__file__).resolve().parent

def int32(x):
    return (x+0x80000000)%0x100000000-0x80000000

def infer(model,image):
    assert len(model)==5372 and len(image)==784
    x=list(memoryview(image).cast('b'))
    offset=0
    stages=[]
    for size,c,n in ((28,1,8),(13,8,16),(5,16,10)):
        kernel=5 if n==10 else 3
        k=kernel*kernel*c
        w=memoryview(model)[offset:offset+k*n].cast('b')
        offset+=k*n
        *bias,shift=struct.unpack_from('<'+'i'*n+'I',model,offset)
        offset+=4*(n+1)
        if not (shift==0 if n==10 else 1<=shift<=24):
            raise ValueError(f'invalid quantization shift {shift} for layer with {n} outputs')
        width=size-kernel+1
        out=[]
        for r in range(width):
            for j in range(width):
                patch=[x[((r+i)*size+j+l)*c+h] for i in range(kernel)
                       for l in range(kernel) for h in range(c)]
                for ch in range(n):
                    z=int32(bias[ch]+sum(a*b for a,b in zip(patch,w[ch::n])))
                    out.append(z if not shift else min(127,max(0,int32(z+(1<<(shift-1)))>>shift)))
        if n==10:
            return stages,out
        x=[max(out[((2*r+i)*width+2*j+l)*n+h] for i in (0,1) for l in (0,1))
           for r in range(width//2) for j in range(width//2) for h in range(n)]
        stages.append(bytes(x))

if __name__=='__main__':
    print(infer((HERE/'model.bin').read_bytes(),(HERE/'input.bin').read_bytes())[1])
