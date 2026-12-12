`include "soc.vh"
// RUN releases CPU reset. A write to RESULT freezes the counters and
// returns memory ownership to the host. RAM survives consecutive runs.
module inference(
    input wire clk,rst_n,go,software,
    input wire upload, input wire [15:0] upload_addr, input wire [31:0] upload_data,
    input wire [31:0] probe, output reg [31:0] value,
    output reg running,finished,failed,output wire dma,acc,
    output reg [31:0] prediction
);
    reg mode;
    wire [31:0] pc,addr,wd;
    wire fetch,valid;
    wire [3:0] mask;
    reg ready;
    reg [31:0] mm_q;
    wire [31:0] cq;
    reg [31:0] iq,ram_q;
    wire mm=addr[31:12]==(`SOC_MMIO_BASE>>12);
    wire c_sel=addr[31:12]==(`SOC_C_BASE>>12);
    wire [31:0] rd=mm ? mm_q : c_sel ? cq : ram_q;
    wire issue=running && valid && !ready && (!dma || mm);
    wire write=issue && mm && mask==15;
    always @(posedge clk) ready<=rst_n && issue;
    rv32_core cpu(.clk(clk),.rst_n(rst_n && running),.irq(1'b0),
        .imem_addr(pc),.imem_en(fetch),.imem_rdata(iq),
        .dmem_addr(addr),.dmem_wdata(wd),.dmem_valid(valid),.dmem_ready(ready),
        .dmem_rdata(rd),.dmem_wstrb(mask));
    (* ram_style="block" *) reg [31:0] imem[0:4095],ram[0:16383];
    initial begin
        $readmemh("imem.hex",imem);
        $readmemh("ram.hex",ram);
    end
    always @(posedge clk) if(fetch) iq<=imem[pc[13:2]];

    reg [31:0] src,dst,len,m,k,n;
    wire [13:0] index;
    wire [9:0] target;
    wire bank_b,writing,dma_error;
    wire dma_start=write && addr==`SOC_REG_DMA_CTRL && wd==1;
    wire acc_start=write && addr==`SOC_REG_CTRL && wd==1 && !dma && !acc;
    copy_dma mover(clk,rst_n && running,dma_start,acc,src,dst,len,
                   dma,dma_error,writing,index,target,bank_b);
    wire host_we=!running && upload;
    wire [13:0] ra=host_we ? upload_addr[15:2] : dma ? index : addr[15:2];
    wire [31:0] din=host_we ? upload_data : wd;
    wire [3:0] wen=host_we ? 4'hf :
        (issue && addr>=`SOC_DMEM_BASE && addr<`SOC_A_BASE) ? mask : 0;
    integer lane;
    always @(posedge clk) begin
        for(lane=0;lane<4;lane=lane+1)
            if(wen[lane]) ram[ra][lane*8+:8]<=din[lane*8+:8];
        ram_q<=ram[ra];
    end

    wire [47:0] aa,ba;
    wire [31:0] ad,bd,cd,job_cycles,job_macs;
    wire [9:0] ca;
    wire cwe,done,err;
    link_operands a_mem(clk,writing && !bank_b,1'b0,target,ram_q,,aa,ad);
    link_operands b_mem(clk,writing && bank_b,1'b0,target,ram_q,,ba,bd);
    link_results c_mem(clk,cwe,ca,cd,addr[11:2],cq);
    os_accel array(.clk(clk),.rst_n(rst_n && running),.start(acc_start),
        .accum(1'b0),.clear_chain(1'b0),.m(m),.k(k),.n(n),
        .busy(acc),.done(done),.error(err),.a_addr(aa),.b_addr(ba),
        .a_data(ad),.b_data(bd),.c_we(cwe),.c_addr(ca),.c_data(cd),
        .cycles(job_cycles),.mac_count(job_macs));

    reg [31:0] ticks,compute,macs,transfer,waiting,l1,l2,fc,kernel;
    reg [31:0] logits[0:9];
    reg acc_error;
    wire [31:0] state=running ? `SOC_STATUS_BUSY : failed ? `SOC_STATUS_ERROR :
                      finished ? `SOC_STATUS_DONE : 0;
    always @(posedge clk) begin
        case(addr)
            `SOC_REG_CPU_CYCLES:mm_q<=ticks;
            `SOC_REG_STATUS:mm_q<=acc ? 1 : (err || acc_error) ? 4 : 2;
            `SOC_REG_DMA_STATUS:mm_q<=dma ? 1 : dma_error ? 4 : 2;
            `SOC_REG_MODE:mm_q<={31'b0,mode};
            `SOC_REG_KERNEL:mm_q<=kernel;
            default:mm_q<=logits[addr[5:2]^4'd8];
        endcase
    end
    always @* begin
        case(probe)
            `SOC_REG_RUN_STATUS:value=state;
            `SOC_REG_RESULT:value=prediction;
            `SOC_REG_CPU_CYCLES:value=ticks;
            `SOC_REG_ACC_CYCLES:value=compute;
            `SOC_REG_MAC_COUNT:value=macs;
            `SOC_REG_DMA_CYCLES:value=transfer;
            `SOC_REG_DMA_WAIT:value=waiting;
            `SOC_REG_LAYER1:value=l1;
            `SOC_REG_LAYER2:value=l2;
            `SOC_REG_FC:value=fc;
            `SOC_REG_KERNEL:value=kernel;
            default:value=logits[probe[5:2]^4'd8];
        endcase
    end
    integer i;
    always @(posedge clk) begin
        if (!rst_n || (go && !running)) begin
            running<=rst_n && go;
            finished<=0; failed<=0; acc_error<=0; mode<=software;
            ticks<=0; compute<=0; macs<=0; transfer<=0; waiting<=0;
            prediction<=32'hffffffff; l1<=0; l2<=0; fc<=0; kernel<=0;
            for(i=0;i<10;i=i+1) logits[i]<=0;
        end else if(running) begin
            ticks<=ticks+1;
            if(dma) begin
                transfer<=transfer+1;
                if(!writing) waiting<=waiting+1;
            end
            if(acc_start) acc_error<=0;
            if(err) acc_error<=1;
            if(done) begin
                compute<=compute+job_cycles;
                macs<=macs+job_macs;
            end
            if(write) case(addr)
                `SOC_REG_DMA_SRC:src<=wd;
                `SOC_REG_DMA_DST:dst<=wd;
                `SOC_REG_DMA_LEN:len<=wd;
                `SOC_REG_M:m<=wd;
                `SOC_REG_K:k<=wd;
                `SOC_REG_N:n<=wd;
                `SOC_REG_LAYER1:l1<=wd;
                `SOC_REG_LAYER2:l2<=wd;
                `SOC_REG_FC:fc<=wd;
                `SOC_REG_KERNEL:kernel<=wd;
                `SOC_REG_RESULT:begin
                    prediction<=wd;
                    running<=0; failed<=wd>9; finished<=(wd<=9);
                end
                default:if(addr>=`SOC_REG_LOGITS && addr<`SOC_REG_LOGITS+40)
                    logits[addr[5:2]^4'd8]<=wd;
            endcase
            if(ticks==32'd50000000) begin
                failed<=1; running<=0;
            end
        end
    end
endmodule
