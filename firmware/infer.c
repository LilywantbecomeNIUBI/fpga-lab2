#include "soc.h"
typedef unsigned U;
typedef signed char I8;
#define REG(a) (*(volatile U *)(a))
#define BUF(a) ((I8 *)(a))
#define PATCH BUF(SOC_DMEM_BASE)
#define CONV BUF(SOC_ACT1_BASE)
#define POOL BUF(SOC_ACT1_BASE+5504)
#define SCORES ((volatile int *)SOC_REG_LOGITS)
#define TIME REG(SOC_REG_CPU_CYCLES)
#ifdef FAST
typedef U Word __attribute__((may_alias));
static inline U max4(U a,U b) {
    U result;
    __asm__(".insn r %3, 0, 0, %0, %1, %2"
            : "=r"(result) : "r"(a),"r"(b),"i"(SOC_INSN_MAX4));
    return result;
}
#endif

static void fail(void) {
    REG(SOC_REG_RESULT)=~0u;
    for (;;) {}
}
static void copy_in(U src,U dst,U bytes) {
    REG(SOC_REG_DMA_SRC)=src;
    REG(SOC_REG_DMA_DST)=dst;
    REG(SOC_REG_DMA_LEN)=(bytes+3)>>2;
    REG(SOC_REG_DMA_CTRL)=1;
    while (REG(SOC_REG_DMA_STATUS)&1) {}
    if (REG(SOC_REG_DMA_STATUS)!=2) fail();
}

#ifdef STREAM
static void gather(U src,U pixels,U bank) {
    REG(SOC_REG_DMA_BANK)=bank;
    REG(SOC_REG_DMA_SRC)=src;
    REG(SOC_REG_DMA_DST)=SOC_A_BASE;
    REG(SOC_REG_DMA_LEN)=pixels;
    REG(SOC_REG_DMA_CTRL)=2;
    while(REG(SOC_REG_DMA_STATUS)&1) {}
    if(REG(SOC_REG_DMA_STATUS)!=2) fail();
}

static void stream_layer(U input,U width,U channels,U n,U weights,U output) {
    U w=width-2,k=9*channels,pitch=width*channels;
    int *bias=(int *)(weights+k*n);
    U shift=bias[n];
    if(!shift || shift>24) fail();
    copy_in(weights,SOC_B_BASE,k*n);
    for(U j=0;j<n;j++) REG(SOC_REG_BIAS+4*j)=bias[j];
    REG(SOC_REG_WINDOW)=w|(pitch<<8)|(1<<16)|((channels==8)<<24);
    REG(SOC_REG_PPU_CTRL)=shift|(3<<8)|((n==16)<<10)|(w<<16);
    REG(SOC_REG_K)=k;
    REG(SOC_REG_N)=n;
    gather(input,2*w,0);
    U bank=0;
    for(U row=0;row<w;row+=2) {
        REG(SOC_REG_PPU_DST)=output;
        REG(SOC_REG_M)=row+1<w ? 2*w : w;
        REG(SOC_REG_CTRL)=SOC_CTRL_START | (bank ? SOC_CTRL_ALT : 0);
        bank^=1;
        input+=2*pitch;
        output+=(w>>1)*n;
        if(row+2<w) gather(input,row+3<w ? 2*w : w,bank);
        while(REG(SOC_REG_STATUS)&1) {}
        if(REG(SOC_REG_STATUS)!=2) fail();
    }
    REG(SOC_REG_PPU_CTRL)=0;
}
#endif

// Convolution rows are lowered into DMEM. B stays resident through a layer.
static void layer(I8 *input,U width,U channels,U n,U weights,U rows_per_batch) {
    U fc=n==10, side=fc?5:3, width_out=width-side+1, k=side*side*channels;
    int *bias=(int *)(weights+k*n);
    U shift=bias[n], software=REG(SOC_REG_MODE);
    if (!fc && (shift==0 || shift>24)) fail();
    if (!software) copy_in(weights,SOC_B_BASE,k*n);
    U remaining=width_out*width_out, row=0,col=0;
    I8 *out=CONV;
    while (remaining) {
        U m=remaining<rows_per_batch ? remaining : rows_per_batch;
#ifdef FAST
        U next=0;
        // Two adjacent patches fit in the 8 KiB below the constant section.
        // The second transfer runs while the first tile group consumes A0.
        if (!software) next=remaining-m<rows_per_batch ? remaining-m : rows_per_batch;
#endif
        I8 *dst=PATCH;
#ifdef FAST
        for(U r=0;r<m+next;r++) {
#else
        for(U r=0;r<m;r++) {
#endif
            I8 *p=input+(row*width+col)*channels;
            for(U h=0;h<side;h++,p+=width*channels) {
#ifdef FAST
                if (!software && channels%4==0) {
                    for(U j=0;j<side*channels;j+=4) {
                        *(Word *)dst=*(Word *)(p+j);
                        dst+=4;
                    }
                    continue;
                }
#endif
                for(U j=0;j<side*channels;j++) *dst++=p[j];
            }
            if (++col==width_out) {row++;col=0;}
        }
#ifdef FAST
        for(U alt=0;alt<=(next!=0);alt++) {
            if(alt) m=next;
#endif
        volatile int *result=(volatile int *)SOC_C_BASE;
        if (software) {
            result=(volatile int *)(SOC_DMEM_BASE+4096);
            U begin=TIME;
            for(U i=0;i<m;i++) for(U j=0;j<n;j++) {
                int sum=0;
                for(U p=0;p<k;p++) sum+=PATCH[i*k+p]*BUF(weights)[p*n+j];
                result[i*n+j]=sum;
            }
            REG(SOC_REG_KERNEL)+=TIME-begin;
        } else {
#ifdef FAST
            if(!alt) {
                REG(SOC_REG_DMA_BANK)=0;
#endif
                copy_in(SOC_DMEM_BASE,SOC_A_BASE,m*k);
#ifdef FAST
            }
#endif
            REG(SOC_REG_M)=m;
            REG(SOC_REG_K)=k;
            REG(SOC_REG_N)=n;
#ifndef FAST
            REG(SOC_REG_CTRL)=SOC_CTRL_START;
#else
            REG(SOC_REG_CTRL)=SOC_CTRL_START | (alt ? SOC_CTRL_ALT : 0);
            if(!alt && next) {
                REG(SOC_REG_DMA_BANK)=1;
                copy_in(SOC_DMEM_BASE+m*k,SOC_A_BASE,next*k);
            }
#endif
            while(REG(SOC_REG_STATUS)&1) {}
            if(REG(SOC_REG_STATUS)!=2) fail();
        }
        for(U i=0;i<m;i++) for(U j=0;j<n;j++) {
            int z=result[i*n+j]+bias[j];
            if(fc) SCORES[j]=z;
            else {
                z=(z+(1<<(shift-1)))>>shift;
                *out++=z<0?0:z>127?127:z;
            }
        }
        remaining-=m;
#ifdef FAST
        }
#endif
    }
    if(fc) return;
    out=POOL;
#ifdef FAST
    if (!software) {
        for(U i=0;i+1<width_out;i+=2) for(U j=0;j+1<width_out;j+=2)
            for(U h=0;h<n;h+=4) {
                I8 *p=CONV+(i*width_out+j)*n+h;
                U a=max4(*(Word *)p,*(Word *)(p+n));
                p+=width_out*n;
                U b=max4(*(Word *)p,*(Word *)(p+n));
                *(Word *)out=max4(a,b);
                out+=4;
            }
        return;
    }
#endif
    for(U i=0;i+1<width_out;i+=2) for(U j=0;j+1<width_out;j+=2)
        for(U h=0;h<n;h++) {
            I8 *p=CONV+(i*width_out+j)*n+h;
            int a=p[0]>p[n]?p[0]:p[n];
            p+=width_out*n;
            int b=p[0]>p[n]?p[0]:p[n];
            *out++=a>b?a:b;
        }
}

void infer(void) {
    U begin=TIME;
#ifdef STREAM
    if(!REG(SOC_REG_MODE)) {
        stream_layer(SOC_ACT0_BASE,28,1,8,SOC_MODEL_BASE,SOC_ACT1_BASE);
        REG(SOC_REG_LAYER1)=TIME-begin;
        begin=TIME;
        stream_layer(SOC_ACT1_BASE,13,8,16,SOC_MODEL_BASE+108,SOC_ACT1_BASE+2048);
        REG(SOC_REG_LAYER2)=TIME-begin;
        begin=TIME;
        REG(SOC_REG_DMA_BANK)=0;
        copy_in(SOC_MODEL_BASE+1328,SOC_B_BASE,4000);
        copy_in(SOC_ACT1_BASE+2048,SOC_A_BASE,400);
        REG(SOC_REG_M)=1;
        REG(SOC_REG_K)=400;
        REG(SOC_REG_N)=10;
        REG(SOC_REG_CTRL)=SOC_CTRL_START;
        while(REG(SOC_REG_STATUS)&1) {}
        if(REG(SOC_REG_STATUS)!=2) fail();
        for(U j=0;j<10;j++)
            SCORES[j]=REG(SOC_C_BASE+4*j)+REG(SOC_MODEL_BASE+5328+4*j);
    } else {
#endif
    layer(BUF(SOC_ACT0_BASE),28,1,8,SOC_MODEL_BASE,128);
    REG(SOC_REG_LAYER1)=TIME-begin;
    begin=TIME;
    layer(POOL,13,8,16,SOC_MODEL_BASE+108,56);
    REG(SOC_REG_LAYER2)=TIME-begin;
    begin=TIME;
    layer(POOL,5,16,10,SOC_MODEL_BASE+1328,1);
#ifdef STREAM
    }
#endif
    U best=0;
    for(U j=1;j<10;j++) if(SCORES[j]>SCORES[best]) best=j;
    REG(SOC_REG_FC)=TIME-begin;
    REG(SOC_REG_RESULT)=best;
}
