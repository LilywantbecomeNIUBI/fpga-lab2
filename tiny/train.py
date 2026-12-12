"""Train a single-encoder classifier on a self-authored, compositional command set."""
import math,struct
import torch
from torch.nn import functional as F
from reference import samples,HERE,inference,tokens
torch.manual_seed(47)
torch.set_num_threads(1)
embed=torch.nn.Parameter(torch.randn(20,8)*0.35)
weights=[torch.nn.Parameter(torch.randn(k,n)*0.18) for k,n in [(8,8)]*4+[(8,16),(16,8),(8,4)]]
opt=torch.optim.AdamW([embed,*weights],lr=.016)

def batch(test):
    ids,labels=zip(*samples(test))
    return torch.tensor(list(map(list,ids))),torch.tensor(labels)

def model(ids):
    q,k,v,out,up,down,head=weights
    x=embed[ids]+embed[16:]
    att=F.softmax((x@q)@(x@k).transpose(1,2)/math.sqrt(8),dim=-1)
    x=F.layer_norm(x+(att@(x@v))@out,(8,))
    x=F.layer_norm(x+F.gelu(x@up)@down,(8,))
    return x.mean(1)@head

def pack(x,scale):
    return (x*scale).round().clamp(-128,127).to(torch.int8).numpy().tobytes()

if __name__=='__main__':
    train,y=batch(False)
    test,t=batch(True)
    for _ in range(180):
        opt.zero_grad()
        F.cross_entropy(model(train),y).backward()
        opt.step()
    with torch.no_grad():
        data=pack(embed,16)+b''.join(pack(w,32) for w in weights)
        data+=struct.pack('<256H',*(round(4096*math.exp(-x/16)) for x in range(256)))
        data+=pack(F.gelu(torch.arange(-128,128)/16),16)
        print('float correct',int((model(test).argmax(1)==t).sum()),len(t))
        ids=tokens('请 关闭 客厅 风扇')
        print('scores',inference(data,ids))
        (HERE/'model.bin').write_bytes(data)
        (HERE/'input.bin').write_bytes(ids)
