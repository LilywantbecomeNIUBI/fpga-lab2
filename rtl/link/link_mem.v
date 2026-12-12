// Broadcast host writes to 4 identical synchronous memories. Each lane has
// an independent byte read address, so arbitrary row strides cannot conflict.
// When idle the host may read back a full word through bank zero.
`timescale 1ns/1ps
module link_operands(
    input wire clk, input wire host_write, input wire host_read,
    input wire [9:0] host_index, input wire [31:0] host_data,
    output wire [31:0] host_q,
    input wire [47:0] lane_addr, output wire [31:0] lane_data
);
    genvar lane;
    generate for (lane=0; lane<4; lane=lane+1) begin: banks
        wire [11:0] addr = lane_addr[lane*12+:12];
        wire [9:0] rd_idx = (lane==0 && host_read) ? host_index : addr[11:2];
        (* ram_style = "block" *) reg [31:0] mem [0:1023];
        reg [31:0] q;
        reg [1:0] offset;
        always @(posedge clk) begin
            if (host_write)
                mem[host_index] <= host_data;
            q <= mem[rd_idx];
            offset <= addr[1:0];
        end
        assign lane_data[lane*8+:8] = q[offset*8+:8];
        if (lane==0) assign host_q = q;
    end endgenerate
endmodule

module link_results(
    input wire clk, input wire we, input wire [9:0] wr_index,
    input wire [31:0] data, input wire [9:0] rd_index, output reg [31:0] q
);
    (* ram_style = "block" *) reg [31:0] mem [0:1023];
    always @(posedge clk) begin
        if (we)
            mem[wr_index] <= data;
        q <= mem[rd_index];
    end
endmodule
