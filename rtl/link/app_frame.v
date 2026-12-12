// Fixed 8 byte headers, optional staged BURST body. Drop bad UART stops, timeouts and CRC failures silently.
// Stop-and-wait: at most one outstanding request. The peer retries on timeout.
`timescale 1ns/1ps
`include "soc.vh"
module app_frame #(parameter integer GAP_CLOCKS = `SOC_CLK_HZ / 10)(
    input wire clk, input wire rst_n,
    input wire [7:0] rx_byte, input wire rx_valid, input wire rx_error,
    output wire [7:0] tx_byte, output wire tx_valid, input wire tx_ready,
    input wire [4:0] burst_index, output wire [31:0] burst_word,
    input wire burst_commit, output reg burst_same,
    output reg [47:0] request, output reg request_valid,
    input wire [47:0] response, input wire response_valid
);
    localparam [7:0] SYNC = `SOC_SYNC, POLY = `SOC_CRC_POLY;
    function [7:0] crc8;
        input [7:0] init_crc;
        input [7:0] value;
        integer i;
        reg [7:0] v;
        begin
            v = init_crc ^ value;
            for (i = 0; i < 8; i = i + 1)
                v = {v[6:0],1'b0} ^ (v[7] ? POLY : 8'd0);
            crc8 = v;
        end
    endfunction

    // A body is opaque until its CRC passes. Remember the previous
    // accepted body separately so that retry identity is byte-exact.
    reg [31:0] staging [0:31], previous [0:31];
    reg [23:0] partial;
    reg [7:0] pos;
    reg body, discard;
    assign burst_word = staging[burst_index];
    always @(posedge clk)
        if (burst_commit) previous[burst_index] <= burst_word;
    reg [2:0] count;
    reg [31:0] gap;
    reg [7:0] rx_crc;
    reg [47:0] payload;
    always @(posedge clk) begin
        request_valid <= 0;
        if (!rst_n || rx_error) begin
            body <= 0;
            discard <= rst_n && (body || discard);
            pos <= 0;
            burst_same <= 0;
            count <= 0;
            gap <= 0;
            rx_crc <= 0;
            payload <= 0;
            request <= 0;
        end else if (rx_valid) begin
            gap <= 0;
            if (discard) begin
                // Ignore malformed packets until an inter-frame timeout.
            end else if (body) begin
                if (pos == {payload[21:16],2'b00}) begin
                    body <= 0;
                    if (rx_crc == rx_byte && !tx_valid && tx_ready) begin
                        request <= payload;
                        request_valid <= 1;
                    end
                end else begin
                    partial <= {rx_byte,partial[23:8]};
                    rx_crc <= crc8(rx_crc,rx_byte);
                    pos <= pos + 1'b1;
                    if (pos[1:0] == 3) begin
                        staging[pos[6:2]] <= {rx_byte,partial};
                        if (previous[pos[6:2]] != {rx_byte,partial}) burst_same <= 0;
                    end
                end
            end else if (count == 0) begin
                if (rx_byte == SYNC) begin
                    rx_crc <= crc8(0,SYNC);
                    count <= 1;
                end
            end else if (count == 7) begin
                count <= 0;
                if (payload[15:8] == `SOC_CMD_BURST) begin
                    if (rx_crc == rx_byte && payload[47:16] != 0 &&
                        payload[47:16] <= `SOC_BURST_WORDS) begin
                        pos <= 0;
                        body <= 1;
                        burst_same <= 1;
                        rx_crc <= 0;
                    end else discard <= 1;
                end else if (rx_crc == rx_byte && !tx_valid && tx_ready) begin
                    request <= payload;
                    request_valid <= 1;
                end
            end else begin
                count <= count + 1'b1;
                payload <= {rx_byte, payload[47:8]};
                rx_crc <= crc8(rx_crc,rx_byte);
            end
        end else if (count != 0 || body || discard) begin
            if (gap == GAP_CLOCKS - 1) begin
                count <= 0;
                body <= 0;
                discard <= 0;
            end else
                gap <= gap + 1'b1;
        end
    end

    reg [55:0] tx_payload;
    reg [7:0] tx_crc;
    reg [3:0] remaining;
    assign tx_valid = (remaining != 0);
    assign tx_byte = (remaining == 1) ? tx_crc : tx_payload[7:0];
    always @(posedge clk) begin
        if (!rst_n) begin
            tx_payload <= 0;
            remaining <= 0;
            tx_crc <= 0;
        end else if (response_valid) begin
            tx_payload <= {response, SYNC};
            remaining <= 8;
            tx_crc <= 0;
        end else if (tx_valid && tx_ready) begin
            remaining <= remaining - 1'b1;
            tx_payload <= {8'b0, tx_payload[55:8]};
            tx_crc <= crc8(tx_crc, tx_payload[7:0]);
        end
    end
endmodule
