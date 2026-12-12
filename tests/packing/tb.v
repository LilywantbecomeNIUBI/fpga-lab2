module tb;
    reg clk=0;
    reg signed [7:0] a,b0,b1;
    wire signed [15:0] x,y;
    packed_mul dut(clk,a,b0,b1,x,y);
    integer i, stop;
    reg [31:0] history [0:3];
    reg signed [15:0] ref0,ref1;
    initial begin
        stop=$test$plusargs("all") ? 16777216 : 65536;
        for(i=0;i<stop+3;i=i+1) begin
            {b1,b0,a}=i[23:0];
            if (stop==65536) b1=b0^8'h80;
            ref0=a*b0;
            ref1=a*b1;
            history[i%4]={ref1,ref0};
            #1 clk=1;
            #1 clk=0;
            if (i>=3 && {y,x}!==history[(i+1)%4]) $fatal(1,"packed mismatch %h",i-3);
        end
        $display("PASS packed products %0d triples",stop);
    end
endmodule
