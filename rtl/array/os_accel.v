`timescale 1ns/1ps
`include "soc.vh"
// One matrix job per START. Each memory lane samples a byte address on
// a rising edge, returning the corresponding byte immediately after it.
// C is written in word units. All three memories have 4 KiB windows.
module os_accel #(parameter SIDE = `SOC_PE_SIDE, PACKED=0) (
    input wire clk, rst_n, start, accum, clear_chain,
    input wire [31:0] m, k, n,
    output wire busy,
    output reg done, error,
    output wire [12*SIDE-1:0] a_addr, b_addr,
    input wire [8*SIDE-1:0] a_data, b_data,
    output wire c_we,
    output wire [9:0] c_addr,
    output wire [31:0] c_data,
    output reg [31:0] cycles, mac_count
);
    localparam IDLE=0, CHECK_A=1, CHECK_B=2, CHECK_C=3,
               SETUP=4, STREAM=5, DRAIN=6, WRITE_C=7;
    reg [2:0] state;

    // Short-circuit invalid 32-bit inputs before narrowing. A single
    // 13x11 multiplier checks each product once, off the streaming path.
    reg [12:0] depth;
    reg [10:0] width_n, rows_left, cols_left;
    reg [12:0] check_lhs;
    reg [10:0] check_rhs;
    wire [23:0] extent = check_lhs * check_rhs;
    reg bad_dim;
    assign busy = (state != IDLE);

    reg [11:0] a_base, a_ptr [0:SIDE-1];
    reg [11:0] b_base, b_ptr;
    reg [9:0] c_base, c_ptr;
    reg [12:0] remaining;
    reg [7:0] drain_left;
    reg [3:0] wr_row, wr_col;
    reg [SIDE-1:0] valid_rows, valid_cols;
    reg returning;
    wire [SIDE*SIDE*32-1:0] sums;
    wire [31:0] active_count;
    // A retained sum belongs to exactly one output tile. Reusing a
    // multi-tile result would silently add the last tile to the first.
    reg reusable, keep_sum;
    reg [10:0] previous_m, previous_n;
    reg [SIDE*SIDE*32-1:0] shadow;
    reg [3:0] end_row, end_col;
    reg writing, first;
    wire last_col = wr_col == end_col;
    wire last_word = last_col && wr_row == end_row;
    wire handoff = state == DRAIN && drain_left == 1 && (!writing || last_word);
    genvar lane;
    generate
        for (lane=0; lane<SIDE; lane=lane+1) begin : readers
            assign a_addr[12*lane+:12] = a_ptr[lane];
            assign b_addr[12*lane+:12] = b_ptr + lane;
        end
    endgenerate

    os_mesh #(.SIDE(SIDE),.PACKED(PACKED)) mesh (
        .clk(clk), .rst_n(rst_n), .clear(state == SETUP && !keep_sum),
        .a_data(a_data), .b_data(b_data),
        .a_valid(valid_rows & {SIDE{returning}}),
        .b_valid(valid_cols & {SIDE{returning}}),
        .sums(sums), .active_count(active_count)
    );

    assign c_we = rst_n && writing;
    assign c_addr = c_ptr + wr_col;
    assign c_data = first ? sums[31:0] : shadow[(wr_row*SIDE + wr_col)*32+:32];

    // Data need no reset. Keep reset out of the 2048-bit shadow CE tree.
    always @(posedge clk) if (first) shadow <= sums;

    integer i;
    always @(posedge clk) begin
        done <= 1'b0;
        error <= 1'b0;
        returning <= state == STREAM;
        if (!rst_n) begin
            state <= IDLE;
            returning <= 0;
            cycles <= 0;
            mac_count <= 0;
            valid_rows <= 0;
            valid_cols <= 0;
            b_ptr <= 0;
            reusable <= 0;
            writing <= 0;
            first <= 0;
            c_ptr <= 0;
            wr_row <= 0;
            wr_col <= 0;
            for (i=0; i<SIDE; i=i+1)
                a_ptr[i] <= 0;
        end else begin
            if (busy) begin
                cycles <= cycles + 1'b1;
                mac_count <= mac_count + active_count;
            end
            if (clear_chain) reusable <= 0;
            // Write element zero live on SETUP, sampling the remaining
            // sums before the synchronous clear. Hold DRAIN if C is busy.
            if (first) begin
                first <= 0;
            end
            if (writing) begin
                if (last_word) writing <= 0;
                else if (!last_col) wr_col <= wr_col + 1'b1;
                else begin
                    wr_col <= 0;
                    wr_row <= wr_row + 1'b1;
                    c_ptr <= c_ptr + width_n;
                end
            end
            case (state)
                IDLE: if (start) begin
                    cycles <= 0;
                    mac_count <= 0;
                    keep_sum <= accum;
                    reusable <= 0;
                    previous_m <= m[10:0];
                    previous_n <= n[10:0];
                    bad_dim <= (accum && (!reusable || m!=previous_m || n!=previous_n)) ||
                               (m==0 || n==0 || k==0 || m>1024 || n>1024 || k>4096);
                    depth <= k[12:0];
                    width_n <= n[10:0];
                    rows_left <= m[10:0];
                    cols_left <= n[10:0];
                    check_lhs <= k[12:0];
                    check_rhs <= m[10:0];
                    a_base <= 0;
                    b_base <= 0;
                    c_base <= 0;
                    state <= CHECK_A;
                end
                CHECK_A: begin
                    bad_dim <= bad_dim || extent > `SOC_A_BYTES;
                    check_rhs <= width_n;
                    state <= CHECK_B;
                end
                CHECK_B: begin
                    bad_dim <= bad_dim || extent > `SOC_B_BYTES;
                    check_lhs <= {2'b0,rows_left};
                    state <= CHECK_C;
                end
                CHECK_C: begin
                    if (bad_dim || extent > (`SOC_C_BYTES/4)) begin
                        error <= 1'b1;
                        state <= IDLE;
                    end else state <= SETUP;
                end
                SETUP: begin
                    // Each lane uses an independent read port. Invalid tail
                    // lanes may wrap addresses, but never assert valid.
                    for (i=0; i<SIDE; i=i+1) begin
                        a_ptr[i] <= a_base + i*depth;
                        valid_rows[i] <= rows_left > i;
                        valid_cols[i] <= cols_left > i;
                    end
                    b_ptr <= b_base;
                    keep_sum <= 0;
                    remaining <= depth;
                    state <= STREAM;
                end
                STREAM: begin
                    // A advances one byte per row, B one complete row.
                    for (i=0; i<SIDE; i=i+1)
                        a_ptr[i] <= a_ptr[i] + 1'b1;
                    b_ptr <= b_ptr + width_n;
                    remaining <= remaining - 1'b1;
                    if (remaining == 1) begin
                        // Last valid MAC = synchronous read + row/column
                        // hops + registered multiplier (four stages if paired).
                        drain_left <= PACKED ? SIDE+SIDE/2+3 : 2*SIDE;
                        state <= DRAIN;
                    end
                end
                DRAIN: begin
                    if (drain_left > 1) drain_left <= drain_left - 1'b1;
                    if (handoff) begin
                        writing <= 1;
                        first <= 1;
                        c_ptr <= c_base + b_base;
                        wr_row <= 0;
                        wr_col <= 0;
                        end_row <= rows_left >= SIDE ? SIDE-1 : rows_left-1'b1;
                        end_col <= cols_left >= SIDE ? SIDE-1 : cols_left-1'b1;
                        if (cols_left > SIDE) begin
                            cols_left <= cols_left - SIDE;
                            b_base <= b_base + SIDE;
                            state <= SETUP;
                        end else if (rows_left > SIDE) begin
                            rows_left <= rows_left - SIDE;
                            cols_left <= width_n;
                            a_base <= a_base + SIDE*depth;
                            b_base <= 0;
                            c_base <= c_base + SIDE*width_n;
                            state <= SETUP;
                        end else state <= WRITE_C;
                    end
                end
                WRITE_C: if (last_word) begin
                    state <= IDLE;
                    reusable <= (previous_m <= SIDE && previous_n <= SIDE);
                    done <= 1'b1;
                end
                default: begin
                    state <= IDLE;
                    error <= 1'b1;
                end
            endcase
        end
    end
endmodule
