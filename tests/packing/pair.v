// Independent wrap directions, partial valid and in-flight synchronous clear.
module pair_tb;
    reg clk=0,rst_n=0,clear=0,av=0,v0=0,v1=0;
    reg [7:0] a=128,b0=128,b1=127;
    wire [63:0] sums;
    wire [1:0] commit;
    os_pair dut(clk,rst_n,clear,a,b0,b1,av,v0,v1,,,,,,,sums,commit);
    always #1 clk=!clk;
    integer j;
    reg signed [31:0] e0,e1;
    initial begin
        repeat(2) @(negedge clk);
        rst_n=1;av=1;v0=1;v1=1;
        repeat(3) @(negedge clk);clear=1;
        @(negedge clk);clear=0;
        e0=0;e1=0;
        for(j=0;j<144000;j=j+1) begin
            v0=j%17!=0; v1=j%19!=0;
            b0=v0?128:8'hxx;
            b1=v1?127:8'hxx;
            if(v0) e0=e0+16384;
            if(v1) e1=e1-16256;
            @(negedge clk);
        end
        av=0; repeat(5) @(negedge clk);
        if(sums!=={e1,e0} || commit!==0 || e0>=0 || e1<=0)
            $fatal(1,"dual sums %h expected %h",sums,{e1,e0});
        $display("PASS dual INT32 wrap, bubbles and clear");
        $finish;
    end
endmodule
