"""Fixed-point single-head Transformer for four-token Chinese commands."""
from pathlib import Path
from itertools import product
from math import isqrt

HERE=Path(__file__).resolve().parent
WORDS=(('请','麻烦','帮忙','现在'),('打开','开启','关闭','关掉'),
       ('客厅','卧室','书房','厨房'),('灯','台灯','风扇','电扇'))
LABELS=('开灯','开风扇','关灯','关风扇')

def samples(test):
    for ids in product(range(4),repeat=4):
        if (sum(ids)%4==0)==test:
            yield bytes(i+4*j for j,i in enumerate(ids)),2*(ids[1]//2)+ids[3]//2

def tokens(text):
    parts=text.split()
    if len(parts)!=4:
        raise ValueError('expected four space-separated tokens')
    return bytes(4*j+WORDS[j].index(w) for j,w in enumerate(parts))

def sat(x):
    return min(127,max(-128,x))

def mat(a,b):
    return [[sum(x*y for x,y in zip(row,col)) for col in zip(*b)] for row in a]

def norm(row):
    centered=[x-(sum(row)+4)//8 for x in row]
    scale=isqrt(32*sum(x*x for x in centered)+256)
    return [sat((1 if x>=0 else -1)*((abs(x)*256+scale//2)//scale)) for x in centered]

def inference(data,ids):
    if len(data)!=1472 or len(ids)!=4 or max(ids)>=16:
        raise ValueError('invalid Tiny model or token IDs')
    raw=memoryview(data).cast('b')
    def matrix(pos,h,w):
        return [list(raw[pos+r*w:pos+(r+1)*w]) for r in range(h)]
    embed=matrix(0,20,8)
    x=[[sat(i+j) for i,j in zip(embed[t],embed[16+r])] for r,t in enumerate(ids)]
    def linear(a,pos,n):
        z=mat(a,matrix(pos,len(a[0]),n))
        return [[sat((v+16)//32) for v in row] for row in z]
    q,k,v=[linear(x,offset,8) for offset in (160,224,288)]
    dots=mat(q,list(zip(*k)))
    att=[]
    for row in dots:
        indices=[min(255,((max(row)-z)*181+4096)//8192) for z in row]
        e=[int.from_bytes(data[704+i*2:706+i*2],'little') for i in indices]
        att.append([(64*b+sum(e)//2)//sum(e) for b in e])
    ctx=[[sat((y+32)//64) for y in row] for row in mat(att,v)]
    def residual(a,b):
        return [norm([x+y for x,y in zip(u,v)]) for u,v in zip(a,b)]
    x=residual(x,linear(ctx,352,8))
    hidden=[[raw[1216+v+128] for v in r] for r in linear(x,416,16)]
    x=residual(x,linear(hidden,544,8))
    return [sum(col) for col in zip(*mat(x,matrix(672,8,4)))]

if __name__=='__main__':
    data=(HERE/'model.bin').read_bytes()
    for test in (False,True):
        cases=list(samples(test))
        scores=[inference(data,x) for x,_ in cases]
        print('test' if test else 'train',sum(v.index(max(v))==y for v,(_,y) in zip(scores,cases)),len(cases))
