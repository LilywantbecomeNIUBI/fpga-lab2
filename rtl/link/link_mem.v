// One true dual-port copy per lane pair per operand. While idle the host owns
// the even ports. Disable odd reads during writes to avoid collisions.
`timescale 1ns/1ps
module link_operands #(parameter SIDE=4) (
    input wire clk, input wire host_write, input wire host_read,
    input wire [9:0] host_index, input wire [31:0] host_data,
    output wire [31:0] host_q,
    input wire [12*SIDE-1:0] lane_addr, output wire [8*SIDE-1:0] lane_data
);
    genvar pair;
    generate for (pair=0; pair<SIDE/2; pair=pair+1) begin: banks
        wire [11:0] even = lane_addr[pair*24+:12];
        wire [11:0] odd = lane_addr[pair*24+12+:12];
        wire [9:0] index_a = host_write || host_read ? host_index : even[11:2];
        (* ram_style = "block" *) reg [31:0] mem [0:1023];
        reg [31:0] qa, qb;
        reg [1:0] off_a, off_b;
        always @(posedge clk) begin
            if (host_write)
                mem[index_a] <= host_data;
            else
                qa <= mem[index_a];
            off_a <= even[1:0];
        end
        always @(posedge clk) begin
            if (!host_write)
                qb <= mem[odd[11:2]];
            off_b <= odd[1:0];
        end
        assign lane_data[pair*16+:8] = qa[off_a*8+:8];
        assign lane_data[pair*16+8+:8] = qb[off_b*8+:8];
        if (pair==0) assign host_q = qa;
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
