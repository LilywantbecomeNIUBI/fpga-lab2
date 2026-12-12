"""Planning limits, not synthesis results. All buffers counted concurrently."""
from math import ceil
from generated import soc as s

# Initial allocation caps for 4x4, to be checked against Vivado hierarchy.
# (LUT, FF, DSP48E1)
LIMITS = dict(cpu=(5000, 8000, 4), array=(4000, 8000, s.PE_SIDE**2+1),
              memory_dma=(3500, 6500, 0), uart_platform=(2500, 5500, 0),
              pmu_other=(1500, 3000, 0))
DEVICE = (20800, 41600, 90, 50)


def plan():
    # 28x28x1 -> valid conv3 -> pool2 -> valid conv3 -> pool2 -> FC10
    # Each channel has int32 bias, multiplier and shift.
    weights = 3*3*1*8 + 3*3*8*16 + 5*5*16*10
    model = weights + (8+16+10)*12
    # Fused bias/ReLU/requant applied per output tile before INT8 storage.
    peak0 = max(28*28, 13*13*8, 5*5*16)
    peak1 = max(26*26*8, 11*11*16, 10*4)
    needs = dict(MODEL=model, ACT0=peak0, ACT1=peak1, A=16*256, B=256*16, C=16*16*4)
    sizes = {k[:-6]:v for k,v in vars(s).items() if k.endswith('_BYTES')
             and k not in ('FRAME_BYTES', 'MMIO_BYTES')}
    for name, need in needs.items():
        if need > sizes[name]:
            raise ValueError(f'{name}: {need} > {sizes[name]}')
    # 1024 x 32 bits per RAMB36, ignore parity. Reserve whole blocks per bank.
    blocks = {}
    for name, size in sizes.items():
        # Each replicated operand memory provides two independent reads.
        copies = ceil(s.PE_SIDE/2) if name in ('A','B') else 1
        blocks[name] = copies * ceil(size / 4096)
    total = tuple(map(sum, zip(*LIMITS.values()))) + (sum(blocks.values()),)
    if any(x > cap for x, cap in zip(total, DEVICE)):
        raise ValueError(f'over budget: {total} vs {DEVICE}')
    return needs, sizes, blocks, total


if __name__ == '__main__':
    needs, sizes, blocks, total = plan()
    print('MNIST / 4x4 OS planning only')
    print('region     need(B)  reserved(B)  RAMB36')
    for name, size in sizes.items():
        print(f'{name:9} {needs.get(name,"-"):7} {size:12} {blocks[name]:7}')
    print('Total reserved bytes:', sum(sizes.values()))
    for name, x, cap in zip(('LUT','FF','DSP','RAMB36'),total,DEVICE):
        print(f'{name}: {x}/{cap} ({100*x/cap:.1f}%), margin {cap-x}')
