"""Check the exported integer model on all MNIST test samples, without torch."""
from pathlib import Path
import gzip, struct
import numpy as np
from reference import HERE

import argparse

def load(name,skip):
    return np.frombuffer(gzip.decompress((data/(name+'.gz')).read_bytes()),np.uint8)[skip:]

def predict(x,model):
    pos=0
    for channels,n in [(1,8),(8,16),(16,10)]:
        d=5 if n==10 else 3
        k=d*d*channels
        w=np.frombuffer(model,np.int8,k*n,pos).reshape(k,n).astype(np.int32)
        pos+=k*n
        bias=np.frombuffer(model,'<i4',n,pos)
        shift=struct.unpack_from('<I',model,pos+4*n)[0]
        pos+=4*n+4
        patches=np.lib.stride_tricks.sliding_window_view(x,(d,d),axis=(1,2))
        z=patches.transpose(0,1,2,4,5,3).reshape(*patches.shape[:3],k)@w+bias
        if not shift:
            return z[:,0,0,:]
        y=np.clip((z+(1<<(shift-1)))>>shift,0,127)
        side=y.shape[1]//2
        x=y[:,:2*side,:2*side].reshape(len(x),side,2,side,2,n).max(axis=(2,4))

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--fashion',action='store_true')
    fashion=parser.parse_args().fashion
    data=HERE.parent/'out'/('fashion' if fashion else 'mnist')
    model=((HERE/'fashion' if fashion else HERE)/'model.bin').read_bytes()
    x=load('t10k-images-idx3-ubyte',16).reshape(-1,28,28,1)
    y=load('t10k-labels-idx1-ubyte',8)
    scores=np.concatenate([predict((batch.astype(np.int32)*127+127)//255,model)
                           for batch in np.array_split(x,100)])
    print('Exported INT8',int((scores.argmax(1)==y).sum()),len(y),scores[:2].tolist())
