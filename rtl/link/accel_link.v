`timescale 1ns/1ps
`include "soc.vh"
// Stage 2 only. No CPU, external DMA or AXI bus.
module accel_link #(
    parameter integer CLKS_PER_BIT = `SOC_CLK_HZ / `SOC_UART_BAUD,
    parameter integer TX_GAP = 0, parameter integer GAP_CLOCKS = `SOC_CLK_HZ
)(
    input wire clk, input wire rst_n, input wire rx, output wire tx, output wire [7:0] diagnostic,
    output reg start, output reg accum, output reg clear_chain, output reg [31:0] m, output reg [31:0] k, output reg [31:0] n,
    input wire busy, input wire done, input wire error,
    input wire [47:0] a_addr, input wire [47:0] b_addr,
    output wire [31:0] a_data, output wire [31:0] b_data,
    input wire c_we, input wire [9:0] c_addr, input wire [31:0] c_data,
    input wire [31:0] cycles, input wire [31:0] mac_count
);
    wire [7:0] rx_byte, tx_byte;
    wire rx_valid, rx_error, tx_valid, tx_ready;
    wire [47:0] req;
    wire req_valid;
    reg [47:0] reply;
    reg reply_valid;
    // Allow the remote bridge to drain a wrapped byte before accepting another.
    wire phy_ready;
    localparam GAP_WIDTH = TX_GAP > 0 ? $clog2(TX_GAP+1) : 1;
    reg [GAP_WIDTH-1:0] cooldown;
    assign tx_ready = phy_ready && cooldown==0;
    reg [3:0] received;
    reg [3:0] events;
    assign diagnostic = {events,received};
    always @(posedge clk) begin
        if (!rst_n) begin
            cooldown <= 0;
            received <= 0;
            events <= 0;
        end else begin
            if (tx_ready && tx_valid) cooldown <= TX_GAP;
            else if (cooldown != 0) cooldown <= cooldown-1'b1;
            if (rx_valid) received <= received + 1'b1;
            events <= events | {reply_valid,req_valid,rx_error,rx_valid && rx_byte==8'ha5};
        end
    end
    app_uart #(.CLKS_PER_BIT(CLKS_PER_BIT)) serial_phy(
        .clk(clk), .rst_n(rst_n), .rx(rx), .tx(tx),
        .rx_byte(rx_byte), .rx_valid(rx_valid), .rx_error(rx_error),
        .tx_byte(tx_byte), .tx_valid(tx_valid && cooldown==0), .tx_ready(phy_ready));
    reg committing;
    reg [4:0] burst_index;
    wire [31:0] burst_word;
    wire burst_same;
    app_frame #(.GAP_CLOCKS(GAP_CLOCKS)) frames(
        .clk(clk), .rst_n(rst_n),
        .rx_byte(rx_byte), .rx_valid(rx_valid), .rx_error(rx_error),
        .tx_byte(tx_byte), .tx_valid(tx_valid), .tx_ready(tx_ready),
        .burst_index(burst_index), .burst_word(burst_word),
        .burst_commit(committing), .burst_same(burst_same),
        .request(req), .request_valid(req_valid),
        .response(reply), .response_valid(reply_valid));

    localparam [7:0] ADDR = `SOC_CMD_ADDR, WRITE = `SOC_CMD_WRITE,
                     READ = `SOC_CMD_READ, ACK = `SOC_CMD_ACK, NAK = `SOC_CMD_NAK;
    wire [7:0] seq_num = req[7:0];
    wire [7:0] cmd = req[15:8];
    wire [31:0] word_in = req[47:16];
    reg [31:0] ptr;
    reg ptr_valid, done_latch, error_latch;
    reg cached;
    reg [47:0] last_req, last_reply;
    wire repeat_seq = cached && seq_num == last_req[7:0];
    wire locked = busy || start;
    wire [31:0] status = (locked ? `SOC_STATUS_BUSY : 0) |
                         ((done_latch || done) ? `SOC_STATUS_DONE : 0) |
                         ((error_latch || error) ? `SOC_STATUS_ERROR : 0);

    function mapped;
        input [31:0] addr;
        begin
            case (addr)
                `SOC_REG_CTRL, `SOC_REG_STATUS, `SOC_REG_M, `SOC_REG_K, `SOC_REG_N,
                `SOC_REG_ACC_CYCLES, `SOC_REG_MAC_COUNT: mapped = 1;
                default: mapped = ((addr >= `SOC_A_BASE && addr < `SOC_A_BASE+`SOC_A_BYTES) ||
                                   (addr >= `SOC_B_BASE && addr < `SOC_B_BASE+`SOC_B_BYTES) ||
                                   (addr >= `SOC_C_BASE && addr < `SOC_C_BASE+`SOC_C_BYTES))
                                   && addr[1:0] == 0;
            endcase
        end
    endfunction

    wire at_a = ptr >= `SOC_A_BASE && ptr < `SOC_A_BASE+`SOC_A_BYTES;
    wire at_b = ptr >= `SOC_B_BASE && ptr < `SOC_B_BASE+`SOC_B_BYTES;
    wire at_c = ptr >= `SOC_C_BASE && ptr < `SOC_C_BASE+`SOC_C_BYTES;
    wire memory_access = at_a || at_b || at_c;
    wire [31:0] a_q, b_q, c_q;
    wire fresh = rst_n && req_valid && !repeat_seq && ptr_valid && !locked;
    wire burst = cmd == `SOC_CMD_BURST;
    wire wr = committing || (fresh && cmd == WRITE);
    wire [31:0] write_data = committing ? burst_word : word_in;
    wire rd = fresh && cmd == READ && word_in == 0;
    link_operands a_mem(
        .clk(clk), .host_write(wr && at_a), .host_read(rd && at_a),
        .host_index(ptr[11:2]), .host_data(write_data), .host_q(a_q),
        .lane_addr(a_addr), .lane_data(a_data));
    link_operands b_mem(
        .clk(clk), .host_write(wr && at_b), .host_read(rd && at_b),
        .host_index(ptr[11:2]), .host_data(write_data), .host_q(b_q),
        .lane_addr(b_addr), .lane_data(b_data));
    link_results c_mem(
        .clk(clk), .we(c_we && rst_n), .wr_index(c_addr), .data(c_data),
        .rd_index(ptr[11:2]), .q(c_q));

    reg [31:0] reject;
    reg [31:0] read_data;
    always @* begin
        reject = 0;
        read_data = 0;
        if (cmd == ADDR) begin
            if (!mapped(word_in))
                reject = `SOC_NAK_ADDR;
        end else if (burst) begin
            if (locked) reject = `SOC_NAK_BUSY;
            else if (!ptr_valid || !(at_a || at_b) ||
                     {1'b0,ptr[11:2]} + {5'b0,word_in[5:0]} > 1024)
                reject = `SOC_NAK_ADDR;
        end else if ((cmd != READ && cmd != WRITE) || (cmd == READ && word_in != 0)) begin
            reject = `SOC_NAK_INVALID;
        end else if (!ptr_valid || !mapped(ptr)) begin
            reject = `SOC_NAK_ADDR;
        end else if (locked && (cmd == WRITE || memory_access)) begin
            reject = `SOC_NAK_BUSY;
        end else if (cmd == WRITE) begin
            case (ptr)
                `SOC_REG_CTRL: if (word_in != `SOC_CTRL_START && word_in != `SOC_CTRL_CLEAR &&
                                  word_in != (`SOC_CTRL_START | `SOC_CTRL_ACCUM))
                                   reject = `SOC_NAK_INVALID;
                `SOC_REG_M, `SOC_REG_K, `SOC_REG_N: reject = 0;
                default: if (!at_a && !at_b) reject = `SOC_NAK_INVALID;
            endcase
        end else begin
            case (ptr)
                `SOC_REG_STATUS: read_data = status;
                `SOC_REG_M: read_data = m;
                `SOC_REG_K: read_data = k;
                `SOC_REG_N: read_data = n;
                `SOC_REG_ACC_CYCLES: read_data = cycles;
                `SOC_REG_MAC_COUNT: read_data = mac_count;
                default: if (!memory_access) reject = `SOC_NAK_INVALID;
            endcase
        end
    end

    // A serial transaction lasts >= 80 bit periods. req is stable through
    // the extra synchronous BRAM latency cycle. Never cache a rejection.
    reg wait_ram;
    wire [31:0] ram_q = at_a ? a_q : (at_b ? b_q : c_q);
    wire [47:0] ack_frame = {wait_ram ? ram_q : read_data, ACK, seq_num};
    always @(posedge clk) begin
        if (!rst_n) begin
            m <= 0;
            k <= 0;
            n <= 0;
            start <= 0;
            accum <= 0;
            clear_chain <= 0;
            ptr <= 0;
            ptr_valid <= 0;
            cached <= 0;
            committing <= 0;
            burst_index <= 0;
            last_req <= 0;
            last_reply <= 0;
            wait_ram <= 0;
            reply <= 0;
            reply_valid <= 0;
            done_latch <= 0;
            error_latch <= 0;
        end else begin
            reply_valid <= 0;
            start <= 0;
            accum <= 0;
            clear_chain <= 0;
            wait_ram <= 0;
            if (done) done_latch <= 1;
            if (error) error_latch <= 1;
            // Stop-and-wait gives at least 80 bit times before another
            // header. Commit at most 32 clocks, ACK only after the last.
            if (committing) begin
                ptr <= ptr + 4;
                burst_index <= burst_index + 1'b1;
                if ({1'b0,burst_index}+6'd1 == word_in[5:0]) begin
                    committing <= 0;
                    cached <= 1;
                    last_req <= req;
                    last_reply <= {32'd0,ACK,seq_num};
                    reply <= {32'd0,ACK,seq_num};
                    reply_valid <= 1;
                end
            end else if (req_valid && repeat_seq) begin
                reply_valid <= 1;
                reply <= (last_req == req && (!burst || burst_same)) ? last_reply : {`SOC_NAK_SEQ, NAK, seq_num};
            end else if (req_valid && reject != 0) begin
                reply_valid <= 1;
                reply <= {reject, NAK, seq_num};
            end else if (req_valid && burst) begin
                committing <= 1;
                burst_index <= 0;
            end else if (req_valid && cmd == READ && memory_access) begin
                wait_ram <= 1;
            end else if (req_valid || wait_ram) begin
                reply_valid <= 1;
                reply <= ack_frame;
                last_reply <= ack_frame;
                last_req <= req;
                cached <= 1;
                ptr <= (cmd == ADDR) ? word_in : ptr + 4;
                ptr_valid <= 1;
                if (cmd == WRITE) begin
                    case (ptr)
                        `SOC_REG_CTRL: begin
                            start <= |(word_in & `SOC_CTRL_START);
                            accum <= |(word_in & `SOC_CTRL_ACCUM);
                            clear_chain <= (word_in == `SOC_CTRL_CLEAR);
                            done_latch <= 0;
                            error_latch <= 0;
                        end
                        `SOC_REG_M: m <= word_in;
                        `SOC_REG_K: k <= word_in;
                        `SOC_REG_N: n <= word_in;
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
