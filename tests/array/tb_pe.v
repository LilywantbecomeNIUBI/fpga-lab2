`timescale 1ns/1ps
// The 4 KiB source windows cannot overflow INT32 in a single job. Stress
// the actual PE over longer streams to verify both wraparound directions.
module tb_pe;
    reg clk=0, rst_n=0, clear=0;
    reg [7:0] a=0, b=0;
    reg av=0, bv=0;
    wire [7:0] east, south;
    wire ev, sv, commit;
    wire [31:0] acc;
    integer result;
    os_pe dut (clk, rst_n, clear, a, b, av, bv, east, south, ev, sv, acc, commit);
    always #5 clk = ~clk;

    task automatic pulse;
        input [7:0] x,y;
        input vx,vy;
        integer sx,sy;
        begin
            a=x; b=y; av=vx; bv=vy;
            @(negedge clk);
            if(acc!==result || ev!==vx || sv!==vy || commit!==(vx&&vy) ||
                east!==x || south!==y) $fatal(1,"PE mismatch");
            sx=$signed(x);
            sy=$signed(y);
            if(vx&&vy) result=result+sx*sy;
        end
    endtask

    initial begin
        repeat(3) @(negedge clk);
        rst_n=1; result=0;
        pulse(1,2,0,1);
        pulse(1,2,1,0);
        repeat(131072) pulse(128,128,1,1);
        pulse(0,0,0,0);
        if(acc!==32'h80000000) $fatal(1,"positive wrap");
        pulse(1,127,1,1);
        clear=1;
        @(negedge clk);
        if (commit!==0 || acc!==0 || ev!==0 || sv!==0) $fatal(1,"clear in flight");
        clear=0; result=0;
        repeat(132105) pulse(128,127,1,1);
        pulse(0,0,0,0);
        if(acc[31]!==0) $fatal(1,"negative wrap");
        $display("PASS PE both wraps, bubbles, flush");
        $finish;
    end
endmodule
