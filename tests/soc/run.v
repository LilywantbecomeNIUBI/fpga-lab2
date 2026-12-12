`include "soc.vh"
module tb;
    reg clk=0,rst=0,go=0;
    wire running,finished,failed,dma,acc;
    wire [31:0] prediction,value;
    integer i;
    always #5 clk=!clk;
    inference dut(clk,rst,go,$test$plusargs("software"),1'b0,16'd0,32'd0,
                  32'd0,value,running,finished,failed,dma,acc,prediction);
    initial begin
        repeat(5) @(negedge clk); rst=1; go=1;
        @(negedge clk);go=0;
        while(running) begin
            if (dut.cpu.trap) $fatal(1,"trap %h %h %h",dut.cpu.xpc,dut.cpu.xi,dut.cpu.cause);
            if (dut.acc_start) $display("job %d %d %d at %d",dut.m,dut.k,dut.n,dut.ticks);
            if(dut.ticks>12000000) $fatal(1,"timeout %h",dut.pc);
            @(negedge clk);
        end
        if(finished!==1) $fatal(1,"failed %h",dut.pc);
        for(i=0;i<10;i=i+1) $display("score %d",$signed(dut.logits[i]));
        $display("stats %d %d %d %d %d %d %d %d %d %d",prediction,dut.ticks,dut.compute,
                 dut.macs,dut.transfer,dut.waiting,dut.l1,dut.l2,dut.fc,dut.kernel);
        $finish;
    end
endmodule
