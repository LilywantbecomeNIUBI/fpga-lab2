`timescale 1ns/1ps
// One output per PE. Forward operands one hop per edge, independently of
// the registered multiplier. A masked (tail) row or column never contributes.
module os_pe (
    input wire clk, rst_n, clear,
    input wire signed [7:0] west, north,
    input wire west_valid, north_valid,
    output reg signed [7:0] east, south,
    output reg east_valid, south_valid,
    (* use_dsp = "no" *) output reg signed [31:0] acc,
    output reg commit
);
    (* use_dsp = "yes" *) reg signed [15:0] product;
    always @(posedge clk) begin
        east <= west;
        south <= north;
        product <= west * north;
        if (!rst_n || clear) begin
            east_valid <= 1'b0;
            south_valid <= 1'b0;
            commit <= 1'b0;
            acc <= 0;
        end else begin
            east_valid <= west_valid;
            south_valid <= north_valid;
            commit <= west_valid && north_valid;
            if (commit)
                acc <= acc + product;
        end
    end
endmodule

// Lane d enters the array d cycles after lane 0. Keep the valid bit in
// the same shift register as the payload so drains and bubbles stay aligned.
module os_skew #(parameter DELAY=0) (
    input wire clk, rst_n, clear,
    input wire [7:0] din,
    input wire valid,
    output wire [7:0] dout,
    output wire out_valid
);
    generate
        if (DELAY == 0) begin : pass_through
            assign dout = din;
            assign out_valid = valid;
        end else begin : delay_line
            reg [8:0] pipe [0:DELAY-1];
            integer i;
            always @(posedge clk) begin
                if (!rst_n || clear) begin
                    for (i=0; i<DELAY; i=i+1)
                        pipe[i] <= 0;
                end else begin
                    pipe[0] <= {valid,din};
                    for (i=1; i<DELAY; i=i+1)
                        pipe[i] <= pipe[i-1];
                end
            end
            assign {out_valid,dout} = pipe[DELAY-1];
        end
    endgenerate
endmodule
