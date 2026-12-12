`timescale 1ns/1ps
// One shared-operand DSP, two independent wrapping INT32 sums. Valid travels
// through exactly the same four registers as packed_mul, including bubbles.
module os_pair(
    input wire clk,rst_n,clear,
    input wire [7:0] a,b0,b1,
    input wire av,v0,v1,
    output reg [7:0] east,s0,s1,
    output reg ev,sv0,sv1,
    output wire [63:0] sums,
    output wire [1:0] commit
);
    wire signed [15:0] p0,p1;
    // A masked column may read uninitialized RAM. Never pack its X bits.
    packed_mul mul(clk,a,v0 ? b0 : 8'd0,v1 ? b1 : 8'd0,p0,p1);
    (* use_dsp="no" *) reg signed [31:0] acc0,acc1;
    reg [7:0] valid;
    assign commit=valid[7:6];
    assign sums={acc1,acc0};
    always @(posedge clk) begin
        east<=a; s0<=b0; s1<=b1;
        if (!rst_n || clear) begin
            ev<=0; sv0<=0; sv1<=0; valid<=0;
            acc0<=0; acc1<=0;
        end else begin
            ev<=av; sv0<=v0; sv1<=v1;
            valid<={valid[5:0],av && v1,av && v0};
            if(commit[0]) acc0<=acc0+p0;
            if(commit[1]) acc1<=acc1+p1;
        end
    end
endmodule
