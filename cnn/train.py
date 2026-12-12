"""Run with torch 2.8 CPU and numpy 2.2.6; assets for hardware are raw LE."""
from pathlib import Path
import argparse
import gzip, hashlib, urllib.request, struct
import numpy as np
import torch
from torch import nn
from torch.nn import functional as F

HERE = Path(__file__).resolve().parent
parser=argparse.ArgumentParser()
parser.add_argument('--fashion',action='store_true')
fashion=parser.parse_args().fashion
CACHE = HERE.parent/'out'/('fashion' if fashion else 'mnist')
ASSETS = HERE/'fashion' if fashion else HERE
ASSETS.mkdir(exist_ok=True)
FASHION_MD5={
    'train-images-idx3-ubyte':'8d4fb7e6c68d591d4c3dfef9ec88bf0d',
    'train-labels-idx1-ubyte':'25c81989df183df01b3e8a0aad5dffbe',
    't10k-images-idx3-ubyte':'bef4ecab320f06d8554ea6380940ec79',
    't10k-labels-idx1-ubyte':'bb300cfdad3c16e7a12a480ee83cd310'
}
CACHE.mkdir(parents=True,exist_ok=True)
torch.set_num_threads(4)
torch.manual_seed(31)

def idx(name,digest,offset):
    file=CACHE/(name+'.gz')
    if fashion:
        digest=FASHION_MD5[name]
    if not file.exists():
        base='tensorflow/tf-keras-datasets/' if fashion else 'cvdf-datasets/mnist/'
        with urllib.request.urlopen('https://storage.googleapis.com/'+base+file.name,timeout=60) as r:
            raw=r.read()
        if hashlib.md5(raw).hexdigest()!=digest:
            raise ValueError('checksum mismatch '+file.name)
        file.write_bytes(raw)
    raw=file.read_bytes()
    if hashlib.md5(raw).hexdigest()!=digest:
        raise ValueError('invalid cached file '+str(file))
    return torch.frombuffer(bytearray(gzip.decompress(raw)[offset:]),dtype=torch.uint8)

x=idx('train-images-idx3-ubyte','f68b3c2dcbeaaa9fbdd348bbdeb94873',16).view(-1,1,28,28).float()/255
y=idx('train-labels-idx1-ubyte','d53e105ee54ea40749a09fcbcd1e9432',8).long()
test=idx('t10k-images-idx3-ubyte','9fb629c4189551a2d022fa330f9573f3',16).view(-1,1,28,28).float()/255
labels=idx('t10k-labels-idx1-ubyte','ec29112dd5afa0611ce80d1b7f02629c',8)
net=nn.Sequential(nn.Conv2d(1,8,3),nn.ReLU(),nn.MaxPool2d(2),nn.Conv2d(8,16,3),
                  nn.ReLU(),nn.MaxPool2d(2),nn.Flatten(),nn.Linear(400,10))
opt=torch.optim.Adam(net.parameters(),lr=.004)
for epoch in range(5):
    for rows in torch.randperm(len(x)).split(128):
        opt.zero_grad()
        F.cross_entropy(net(x[rows]),y[rows]).backward()
        opt.step()
    print('epoch',epoch+1,flush=True)

with torch.no_grad():
    q=(test*127).round()
    (ASSETS/'input.bin').write_bytes(q[0].byte().numpy().tobytes())
    (ASSETS/'second.bin').write_bytes(q[1].byte().numpy().tobytes())
    packed=bytearray()
    scale=127
    for layer,target in zip([net[0],net[3],net[7]],[32,8,None]):
        ws=127/layer.weight.abs().max().item()
        weight=(layer.weight*ws).round()
        bias=(layer.bias*ws*scale).round()
        if target:
            shift=round(np.log2(scale*ws/target))
            scale=scale*ws/(2**shift)
            q=torch.cat([F.conv2d(batch,weight,bias) for batch in q.split(256)])
            q=F.max_pool2d(((q+2**(shift-1))/(2**shift)).floor().clamp(0,127),2)
            w=weight.permute(2,3,1,0)
        else:
            shift=0
            q=q.reshape(-1,400) @ weight.T+bias
            w=weight.view(10,16,5,5).permute(2,3,1,0)
        packed+=w.to(torch.int8).contiguous().numpy().tobytes()
        packed+=bias.numpy().astype('<i4').tobytes()+struct.pack('<I',shift)
    (ASSETS/'model.bin').write_bytes(packed)
    for name,values in [('float',torch.cat([net(batch) for batch in test.split(128)])),('int8',q)]:
        print(name,int((values.argmax(1)==labels).sum()),len(labels))
    print('sample 0',int(labels[0]),q[0].tolist(),len(packed))
