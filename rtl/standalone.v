`timescale 1ns/1ps
`include "soc.vh"
module standalone #(parameter integer TX_GAP=0, parameter integer CLKS_PER_BIT = `SOC_CLK_HZ / `SOC_UART_BAUD)(
    input wire clk, rst_n, rx, output wire tx, output wire [7:0] led, output wire [7:0] diagnostic
);
    wire start, accum, clear_chain, busy, done, error, c_we;
    wire [31:0] m,k,n,cycles,mac_count;
    wire [47:0] a_addr,b_addr;
    wire [31:0] a_data,b_data,c_data;
    wire [9:0] c_addr;
    accel_link #(.TX_GAP(TX_GAP),.CLKS_PER_BIT(CLKS_PER_BIT)) link_unit(
        .clk(clk),.rst_n(rst_n),.rx(rx),.tx(tx),.diagnostic(diagnostic),
        .start(start),.accum(accum),.clear_chain(clear_chain),.m(m),.k(k),.n(n),.busy(busy),.done(done),.error(error),
        .a_addr(a_addr),.b_addr(b_addr),.a_data(a_data),.b_data(b_data),
        .c_we(c_we),.c_addr(c_addr),.c_data(c_data),.cycles(cycles),.mac_count(mac_count));
    os_accel compute(
        .clk(clk),.rst_n(rst_n),
        .start(start),.accum(accum),.clear_chain(clear_chain),.m(m),.k(k),.n(n),.busy(busy),.done(done),.error(error),
        .a_addr(a_addr),.b_addr(b_addr),.a_data(a_data),.b_data(b_data),
        .c_we(c_we),.c_addr(c_addr),.c_data(c_data),.cycles(cycles),.mac_count(mac_count));

    // Latched last job outcome for human observation, independent of status reads.
    reg [1:0] outcome;
    reg [3:0] jobs;
    always @(posedge clk) begin
        if (!rst_n) begin
            outcome <= 0;
            jobs <= 0;
        end else if (start) begin
            jobs <= jobs + 1'b1;
            outcome <= 0;
        end else if (done || error)
            outcome <= {error,done};
    end
    assign led = {jobs,outcome,busy,rst_n};
endmodule
