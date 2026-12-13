`include "soc.vh"
module tb #(parameter SIDE=`SOC_PE_SIDE,PACKED=0, FAST=0);
    reg clk=0,rst=0,go=0;
    wire running,finished,failed,dma,acc;
    wire [31:0] prediction,value;
    integer i;
    always #5 clk=!clk;
    wire software=$test$plusargs("software");
    inference #(.SIDE(SIDE),.PACKED(PACKED),.FAST(FAST)) dut(clk,rst,go,software,1'b0,16'd0,32'd0,
                  32'd0,value,running,finished,failed,dma,acc,prediction);
    localparam BASE1=`SOC_ACT1_BASE/4, BASE2=(`SOC_ACT1_BASE+2048)/4;
    localparam WORDS1=13*13*8/4, WORDS2=5*5*16/4;
    reg [31:0] expected[0:WORDS1+WORDS2-1];
    // A stream run must not lower pixels into scratch RAM or load
    // convolution C values. Only FC may read C.
    always @(posedge clk) if(dut.STREAM && running && !software && dut.issue) begin
        if(dut.post && dut.c_sel) $fatal(1,"CPU read convolution C");
        if(dut.addr>=`SOC_ACT0_BASE && dut.addr<`SOC_A_BASE)
            $fatal(1,"CPU accessed activation RAM");
        if(dut.addr>=`SOC_DMEM_BASE && dut.addr<`SOC_DMEM_BASE+8192 && |dut.mask)
            $fatal(1,"CPU wrote patch RAM");
    end
    initial begin
        if(dut.STREAM) $readmemh("pool.hex",expected);
        repeat(5) @(negedge clk); rst=1; go=1;
        @(negedge clk);go=0;
        while(running) begin
            if (dut.cpu.trap) $fatal(1,"trap %h %h %h",dut.cpu.xpc,dut.cpu.xi,dut.cpu.cause);
            if (dut.acc_start) $display("job %d %d %d at %d",dut.m,dut.k,dut.n,dut.ticks);
            if(dut.ticks>12000000) $fatal(1,"timeout %h",dut.pc);
            @(negedge clk);
        end
        if(finished!==1) $fatal(1,"failed %h",dut.pc);
        if(dut.STREAM && !software) begin
            for(i=0;i<WORDS1+WORDS2;i=i+1)
                if(dut.ram[i<WORDS1 ? BASE1+i : BASE2+i-WORDS1]!==expected[i])
                    $fatal(1,"pooled activation mismatch word %d",i);
        end
        for(i=0;i<10;i=i+1) $display("score %d",$signed(dut.logits[i]));
        $display("stats %d %d %d %d %d %d %d %d %d %d",prediction,dut.ticks,dut.compute,
                 dut.macs,dut.transfer,dut.waiting,dut.l1,dut.l2,dut.fc,dut.kernel);
        $display("PMU overlap=%0d mem_ops=%0d mem_wait=%0d max4=%0d",
                  dut.overlap,dut.mem_ops,dut.mem_wait,dut.max4_count);
        if (dut.STREAM && !software && (dut.transfer!==11131 || dut.waiting!==6026))
            $fatal(1,"unexpected stream DMA counters");
        if (FAST && !$test$plusargs("software") &&
            (dut.overlap==0 || dut.max4_count!==(dut.STREAM ? 0 : 1314))) $fatal(1,"no overlap or MAX4");
        $finish;
    end
endmodule
