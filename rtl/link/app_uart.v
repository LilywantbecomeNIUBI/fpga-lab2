// 8-N-1 on remote_fpga's application UART. CLKS_PER_BIT must be >= 4.
`timescale 1ns/1ps
module app_uart #(parameter integer CLKS_PER_BIT = 434)(
    input wire clk, input wire rst_n,
    input wire rx, output wire tx,
    output reg [7:0] rx_byte, output reg rx_valid, output reg rx_error,
    input wire [7:0] tx_byte, input wire tx_valid, output wire tx_ready
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] sync_rx;
    reg [3:0] rx_pos;
    reg [15:0] rx_tick;
    reg [7:0] rx_shift;
    always @(posedge clk) begin
        if (!rst_n)
            sync_rx <= 2'b11;
        else
            sync_rx <= {sync_rx[0], rx};
    end

    // Verify the start bit at its midpoint. Sample subsequent bits one bit apart.
    always @(posedge clk) begin
        rx_valid <= 0;
        rx_error <= 0;
        if (!rst_n) begin
            rx_pos <= 0;
            rx_tick <= 0;
            rx_byte <= 0;
            rx_shift <= 0;
        end else if (rx_pos == 0) begin
            if (!sync_rx[1]) begin
                rx_pos <= 1;
                rx_tick <= CLKS_PER_BIT/2 - 1;
            end
        end else if (rx_tick != 0) begin
            rx_tick <= rx_tick - 1'b1;
        end else begin
            rx_tick <= CLKS_PER_BIT - 1;
            if (rx_pos == 1)
                rx_pos <= sync_rx[1] ? 0 : 2;
            else if (rx_pos == 10) begin
                rx_pos <= 0;
                rx_valid <= sync_rx[1];
                rx_error <= !sync_rx[1];
                rx_byte <= rx_shift;
            end else begin
                rx_shift <= {sync_rx[1], rx_shift[7:1]};
                rx_pos <= rx_pos + 1'b1;
            end
        end
    end

    reg [3:0] tx_left;
    reg [15:0] tx_tick;
    reg [9:0] tx_shift;
    assign tx = tx_shift[0];
    assign tx_ready = (tx_left == 0);
    always @(posedge clk) begin
        if (!rst_n) begin
            tx_left <= 0;
            tx_tick <= 0;
            tx_shift <= 10'h3ff;
        end else if (tx_ready) begin
            if (tx_valid) begin
                tx_shift <= {1'b1, tx_byte, 1'b0};
                tx_tick <= CLKS_PER_BIT - 1;
                tx_left <= 10;
            end
        end else if (tx_tick != 0) begin
            tx_tick <= tx_tick - 1'b1;
        end else begin
            tx_shift <= {1'b1, tx_shift[9:1]};
            tx_tick <= CLKS_PER_BIT - 1;
            tx_left <= tx_left - 1'b1;
        end
    end
endmodule
