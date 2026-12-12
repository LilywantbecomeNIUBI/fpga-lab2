// Isolated shared-operand experiment. One pair per clock. Sample inputs
// at t, register the packed operand at t+1, product at t+2 and split at t+3.
module packed_mul (
    input wire clk,
    input wire signed [7:0] a,b0,b1,
    output reg signed [15:0] p0,p1
);
    reg signed [24:0] lo, hi, pair;
    reg signed [17:0] factor, delayed;
    (* use_dsp = "yes" *) reg signed [42:0] product;
    always @(posedge clk) begin
        lo <= b0;
        hi <= {b1[7],b1,16'b0};
        factor <= a;
        pair <= hi + lo;
        delayed <= factor;
        product <= pair * delayed;
        p0 <= product[15:0];
        // Undo the borrow from a negative low product, modulo 2^16.
        p1 <= product[31:16] + product[15];
    end
endmodule
