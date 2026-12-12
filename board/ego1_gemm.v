`timescale 1ns/1ps
`include "soc.vh"
module ego1_gemm #(parameter integer BAUD = `SOC_UART_BAUD, parameter integer GAP_BITS=60)(
    input wire clk, rst_n, rx, output wire tx, output wire [7:0] led
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_sync = 0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] sync_rx = 2'b11;
    always @(posedge clk) reset_sync <= {reset_sync[0],rst_n};
    always @(posedge clk) sync_rx <= {sync_rx[0],rx};
    reg run = 0; always @(posedge clk) run <= reset_sync[1];
    wire app_rx,app_tx; wire [7:0] diagnostic;
    remote_fpga #(.HAS_KEYBOARD(0),.UART_ENABLE(1),.CLK_FREQ(`SOC_CLK_HZ),.UART_BPS(BAUD)) platform(
        .sys_clk(clk),.sys_rst_n(run),.uart_rx(sync_rx[1]),.uart_tx(tx),
        .remote_uart_rx(app_rx),.remote_uart_tx(app_tx),.keyboard_col(4'hf),
        .led({16'd0,diagnostic,led}),.seg_segment(8'd0),.seg_bit(8'd0),
        .keyboard_row(),.switch(),.button());
    standalone #(.TX_GAP(GAP_BITS*(`SOC_CLK_HZ/BAUD)),.CLKS_PER_BIT(`SOC_CLK_HZ / BAUD)) core(
        .clk(clk),.rst_n(run),.rx(app_rx),.tx(app_tx),.led(led),.diagnostic(diagnostic));
endmodule
