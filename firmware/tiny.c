// Four tokens, one attention head, eight features. CPU handles fixed-point
// nonlinearities. Every dense projection and both attention products use OS.
#include "soc.h"
typedef unsigned U;
typedef signed char I8;
#define REG(a) (*(volatile U *)(a))
#define PTR(off) ((I8 *)(SOC_DMEM_BASE+(off)))
#define MODEL(off) ((const I8 *)(SOC_MODEL_BASE+(off)))
#define C ((volatile int *)SOC_C_BASE)
#define TIME REG(SOC_REG_CPU_CYCLES)
static void fail(void) {
    REG(SOC_REG_RESULT)=~0u;
    for(;;) {}
}
static void load(const I8 *src,U dst,U bytes) {
    REG(SOC_REG_DMA_SRC)=(U)src;
    REG(SOC_REG_DMA_DST)=dst;
    REG(SOC_REG_DMA_LEN)=bytes>>2;
    REG(SOC_REG_DMA_CTRL)=1;
    while(REG(SOC_REG_DMA_STATUS)&1) {}
    if(REG(SOC_REG_DMA_STATUS)!=2) fail();
}
static I8 clamp(int x) {return x>127?127:x<-128?-128:x;}
static void gemm(const I8 *a,const I8 *b,U k,U n,I8 *out,U shift) {
    load(a,SOC_A_BASE,4*k);
    load(b,SOC_B_BASE,k*n);
    REG(SOC_REG_M)=4;
    REG(SOC_REG_K)=k;
    REG(SOC_REG_N)=n;
    REG(SOC_REG_CTRL)=SOC_CTRL_START;
    while(REG(SOC_REG_STATUS)&1) {}
    if(REG(SOC_REG_STATUS)!=2) fail();
    if(out) for(U i=0;i<4*n;i++)
        out[i]=clamp((C[i]+(1<<(shift-1)))>>shift);
}
// Nonnegative round-to-nearest quotient, no RV32M division instructions.
// Quotients fit in nine bits for both normalized bytes and probabilities.
static U rounded(U x,U d) {
    U q=0;
    x+=d>>1;
    for(int j=8;j>=0;j--) if(x>=(d<<j)) {x-=d<<j; q|=1u<<j;}
    return q;
}
static void add_norm(I8 *x,const I8 *delta) {
    for(U i=0;i<32;i+=8) {
        int mean=0, v[8];
        for(U j=0;j<8;j++) {v[j]=x[i+j]+delta[i+j];mean+=v[j];}
        mean=(mean+4)>>3;
        U ss=256,d=0;
        for(U j=0;j<8;j++) {v[j]-=mean;ss+=32*v[j]*v[j];}
        for(U bit=4096;bit;bit>>=1) {
            U candidate=d|bit;
            if(candidate*candidate<=ss) d=candidate;
        }
        for(U j=0;j<8;j++) {
            int z=v[j],q=rounded((z<0?-z:z)*256,d);
            x[i+j]=clamp(z<0?-q:q);
        }
    }
}
static void softmax(I8 *p) {
    const unsigned short *exp_lut=(const unsigned short *)MODEL(704);
    for(U i=0;i<16;i+=4) {
        int mx=C[i];
        for(U j=1;j<4;j++) if(C[i+j]>mx) mx=C[i+j];
        U sum=0,e[4];
        for(U j=0;j<4;j++) {
            U t=((mx-C[i+j])*181+4096)>>13;
            e[j]=exp_lut[t>255?255:t];
            sum+=e[j];
        }
        for(U j=0;j<4;j++) p[i+j]=rounded(e[j]*64,sum);
    }
}
void infer(void) {
    I8 *x=PTR(0),*q=PTR(32),*k=PTR(64),*kt=PTR(96),*v=PTR(128);
    I8 *p=PTR(160),*ctx=PTR(176),*delta=PTR(208),*h=PTR(240);
    const unsigned char *ids=(const unsigned char *)SOC_ACT0_BASE;
    for(U i=0;i<4;i++) {
        if(ids[i]>=16) fail();
        for(U j=0;j<8;j++)
            x[i*8+j]=clamp(MODEL(0)[ids[i]*8+j]+MODEL(128)[i*8+j]);
    }
    U start=TIME;
    gemm(x,MODEL(160),8,8,q,5);
    gemm(x,MODEL(224),8,8,k,5);
    gemm(x,MODEL(288),8,8,v,5);
    for(U i=0;i<4;i++) for(U j=0;j<8;j++) kt[j*4+i]=k[i*8+j];
    gemm(q,kt,8,4,0,0);
    U t=TIME;
    softmax(p);
    REG(SOC_REG_KERNEL)=TIME-t;
    gemm(p,v,4,8,ctx,6);
    gemm(ctx,MODEL(352),8,8,delta,5);
    add_norm(x,delta);
    REG(SOC_REG_LAYER1)=TIME-start;
    start=TIME;
    gemm(x,MODEL(416),8,16,h,5);
    for(U i=0;i<64;i++) h[i]=MODEL(1216)[h[i]+128];
    gemm(h,MODEL(544),16,8,delta,5);
    add_norm(x,delta);
    REG(SOC_REG_LAYER2)=TIME-start;
    start=TIME;
    gemm(x,MODEL(672),8,4,0,0);
    U best=0;
    int top=0;
    for(U j=0;j<4;j++) {
        int s=C[j]+C[j+4]+C[j+8]+C[j+12];
        REG(SOC_REG_LOGITS+4*j)=s;
        if(!j || s>top) {top=s;best=j;}
    }
    REG(SOC_REG_FC)=TIME-start;
    REG(SOC_REG_RESULT)=best;
}
