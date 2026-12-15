`include "soc.vh"
// RUN releases CPU reset. A write to RESULT freezes the counters and
// returns memory ownership to the host. RAM survives consecutive runs.
module inference #(parameter SIDE=`SOC_PE_SIDE, PACKED=0, FAST=0) (
    input wire clk,rst_n,go,software,
    input wire upload, input wire [15:0] upload_addr, input wire [31:0] upload_data,
    input wire [31:0] probe, output reg [31:0] value,
    output reg running,finished,failed,output wire dma,acc,
    output reg [31:0] prediction
);
`ifdef SOC_STREAM
    localparam STREAM=1;
`else
    localparam STREAM=0;
`endif
`ifdef SOC_100
    localparam FULL_CLOCK=1;
`else
    localparam FULL_CLOCK=0;
`endif
    reg mode;
    reg [31:0] window_cfg,ppu_ctrl;
    reg [15:0] ppu_dst;
    wire core_busy,draining,post_we;
    wire [15:0] post_addr;
    wire [7:0] post_data;
    wire post=STREAM && ppu_ctrl[8];
    assign acc=core_busy || (STREAM && draining);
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
    wire retired;
    wire [31:0] insn;
    rv32_core #(.MAX4_OPCODE(FAST ? `SOC_INSN_MAX4 : 0)) cpu(
        .trace_valid(retired),.trace_insn(insn),.clk(clk),.rst_n(rst_n && running),.irq(1'b0),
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
    reg dma_bank,active_bank;
    wire alt_start = FAST && wd==(`SOC_CTRL_START | `SOC_CTRL_ALT);
    wire acc_start=write && addr==`SOC_REG_CTRL &&
                   (wd==`SOC_CTRL_START || alt_start) && !dma && !acc;
    // B is common to every tile. Only the inactive A bank is safe to fill.
    wire conflict=acc && (!FAST || dst[31:12]!=(`SOC_A_BASE>>12) || dma_bank==active_bank);
    always @(posedge clk) begin
        if(!rst_n || !running) begin dma_bank<=0; active_bank<=0; end
        else begin
            if(FAST && !dma && write && addr==`SOC_REG_DMA_BANK) dma_bank<=wd[0];
            if(acc_start) active_bank<=alt_start;
        end
    end
    wire linear_busy,linear_error,linear_we,linear_b;
    wire win_busy,win_error,win_we;
    wire [13:0] linear_idx,win_idx;
    wire [9:0] linear_target,win_target;
    wire [31:0] win_data;
    reg window_mode;
    wire command=write && addr==`SOC_REG_DMA_CTRL && !dma;
    always @(posedge clk) begin
        if(!rst_n || !running) begin
            window_mode<=0; ppu_ctrl<=0;
        end else begin
            if(command) window_mode<=STREAM && wd==2;
            if(write && !dma && addr==`SOC_REG_WINDOW) window_cfg<=wd;
            if(write && !acc && addr==`SOC_REG_PPU_CTRL) ppu_ctrl<=wd;
            if(write && !acc && addr==`SOC_REG_PPU_DST) ppu_dst<=wd;
        end
    end
    copy_dma mover(clk,rst_n && running,dma_start && !dma,conflict,src,dst,len,
                   linear_busy,linear_error,linear_we,linear_idx,linear_target,linear_b);
    windows gather(clk,rst_n && running,command && STREAM && wd==2,
                   conflict || dst!=`SOC_A_BASE,src,window_cfg,len,ram_q,
                   win_busy,win_error,win_idx,win_we,win_target,win_data);
    assign dma=linear_busy || (STREAM && win_busy);
    assign dma_error=window_mode ? win_error : linear_error;
    assign index=window_mode ? win_idx : linear_idx;
    assign target=window_mode ? win_target : linear_target;
    assign bank_b=!window_mode && linear_b;
    assign writing=window_mode ? win_we : linear_we;
    wire [31:0] payload=window_mode ? win_data : ram_q;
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

    wire [12*SIDE-1:0] aa,ba;
    wire [8*SIDE-1:0] ad,bd;
    wire [31:0] cd,job_cycles,job_macs;
    wire [9:0] ca;
    wire cwe,done,err;
    wire [8*SIDE-1:0] a0,a1;
    link_operands #(.SIDE(SIDE)) a_mem(clk,writing && !bank_b && !dma_bank,1'b0,target,payload,,aa,a0);
    generate if (FAST) begin : pingpong
        link_operands #(.SIDE(SIDE)) alt_mem(clk,writing && !bank_b && dma_bank,1'b0,target,payload,,aa,a1);
        assign ad=active_bank ? a1 : a0;
    end else assign ad=a0;
    endgenerate
    link_operands #(.SIDE(SIDE)) b_mem(clk,writing && bank_b,1'b0,target,payload,,ba,bd);
    ppu postprocess(clk,rst_n && running,
        write && !acc && addr[31:6]==(`SOC_REG_BIAS>>6),addr[5:2],wd,
        ppu_ctrl,ppu_dst,cwe && post,ca,cd,draining,post_we,post_addr,post_data);
    // Independent RAM write port lets the next strip read the source ACT.
    integer byte_lane;
    always @(posedge clk)
        for(byte_lane=0;byte_lane<4;byte_lane=byte_lane+1)
            if(STREAM && running && post_we && post_addr>=`SOC_ACT1_BASE && post_addr[1:0]==byte_lane)
                ram[post_addr[15:2]][byte_lane*8+:8]<=post_data;
    link_results c_mem(clk,cwe && !post,ca,cd,addr[11:2],cq);
    os_accel #(.SIDE(SIDE),.PACKED(PACKED)) array(.clk(clk),.rst_n(rst_n && running),.start(acc_start),
        .accum(1'b0),.clear_chain(1'b0),.m(m),.k(k),.n(n),
        .busy(core_busy),.done(done),.error(err),.a_addr(aa),.b_addr(ba),
        .a_data(ad),.b_data(bd),.c_we(cwe),.c_addr(ca),.c_data(cd),
        .cycles(job_cycles),.mac_count(job_macs));

    reg [31:0] ticks,compute,macs,transfer,waiting,l1,l2,fc,kernel;
    reg [31:0] overlap,mem_ops,mem_wait,max4_count;
    reg [31:0] logits[0:9];
    reg acc_error;
    wire [31:0] state=running ? `SOC_STATUS_BUSY : failed ? `SOC_STATUS_ERROR :
                      finished ? `SOC_STATUS_DONE : 0;
    always @(posedge clk) begin
        case(addr)
            `SOC_REG_CPU_CYCLES:mm_q<=ticks;
            `SOC_REG_STATUS:mm_q<=acc ? 1 : (err || acc_error) ? 4 : 2;
            `SOC_REG_DMA_STATUS:mm_q<=dma ? 1 : dma_error ? 4 : 2;
            `SOC_REG_DMA_BANK:mm_q<={31'b0,dma_bank};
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
            `SOC_REG_CONFIG:value=SIDE | (PACKED<<8) | (FAST<<9) | (STREAM<<10) | (FULL_CLOCK<<11);
            `SOC_REG_OVERLAP:value=overlap;
            `SOC_REG_MEM_OPS:value=mem_ops;
            `SOC_REG_MEM_WAIT:value=mem_wait;
            `SOC_REG_MAX4_COUNT:value=max4_count;
            default:value=logits[probe[5:2]^4'd8];
        endcase
    end
    integer i;
    always @(posedge clk) begin
        if (!rst_n || (go && !running)) begin
            running<=rst_n && go;
            finished<=0; failed<=0; acc_error<=0; mode<=software;
            overlap<=0; mem_ops<=0; mem_wait<=0; max4_count<=0;
            ticks<=0; compute<=0; macs<=0; transfer<=0; waiting<=0;
            prediction<=32'hffffffff; l1<=0; l2<=0; fc<=0; kernel<=0;
            for(i=0;i<10;i=i+1) logits[i]<=0;
        end else if(running) begin
            if(dma && acc) overlap<=overlap+1;
            if(valid && ready) mem_ops<=mem_ops+1;
            if(valid && !ready) mem_wait<=mem_wait+1;
            if(FAST && retired && insn[6:0]==`SOC_INSN_MAX4 && insn[14:12]==0) max4_count<=max4_count+1;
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
            if(ticks==`SOC_CORE_HZ) begin
                failed<=1; running<=0;
            end
        end
    end
endmodule
