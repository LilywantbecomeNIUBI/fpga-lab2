`timescale 1ns/1ps
module os_mesh #(parameter SIDE=4, PACKED=0) (
    input wire clk, rst_n, clear,
    input wire [8*SIDE-1:0] a_data, b_data,
    input wire [SIDE-1:0] a_valid, b_valid,
    output wire [32*SIDE*SIDE-1:0] sums,
    output reg [31:0] active_count
);
    // Horizontal wires are row-major, vertical wires column-major.
    wire [7:0] h [0:SIDE*(SIDE+1)-1], v [0:SIDE*(SIDE+1)-1];
    wire hv [0:SIDE*(SIDE+1)-1], vv [0:SIDE*(SIDE+1)-1];
    wire [SIDE*SIDE-1:0] commit;
    localparam COUNT_BITS = $clog2(SIDE+1);
    reg [COUNT_BITS-1:0] row_macs [0:SIDE-1];
    genvar r, c;
    generate
        for (r=0; r<SIDE; r=r+1) begin : lanes
            localparam EDGE = r*(SIDE+1);
            os_skew #(.DELAY(r)) skew_a (
                clk, rst_n, clear, a_data[8*r+:8], a_valid[r], h[EDGE], hv[EDGE]
            );
            os_skew #(.DELAY(PACKED ? r/2 : r)) skew_b (
                clk, rst_n, clear, b_data[8*r+:8], b_valid[r], v[EDGE], vv[EDGE]
            );
            for (c=0; c<SIDE; c=c+1) begin : cells
                localparam HOP = EDGE+c;
                localparam DROP = c*(SIDE+1)+r;
                localparam P = r*SIDE+c;
                if (PACKED && c%2==0) begin : dual
                    // Both columns meet the same K at this hop. B travels down
                    // independently, A advances one pair per cycle.
                    localparam NEXT = DROP+SIDE+1;
                    os_pair pair_pe (
                        clk,rst_n,clear,h[HOP],v[DROP],v[NEXT],
                        hv[HOP],vv[DROP],vv[NEXT],
                        h[HOP+2],v[DROP+1],v[NEXT+1],
                        hv[HOP+2],vv[DROP+1],vv[NEXT+1],
                        sums[32*P+:64],commit[P+:2]
                    );
                end else if (!PACKED) begin : single
                    os_pe pe (
                        .clk(clk), .rst_n(rst_n), .clear(clear),
                        .west(h[HOP]), .north(v[DROP]),
                        .west_valid(hv[HOP]), .north_valid(vv[DROP]),
                        .east(h[HOP+1]), .south(v[DROP+1]),
                        .east_valid(hv[HOP+1]), .south_valid(vv[DROP+1]),
                        .acc(sums[32*P+:32]), .commit(commit[P])
                    );
                end
            end

            // Count actual MACs, including those committed while draining.
            integer j;
            reg [COUNT_BITS-1:0] pop;
            always @* begin
                pop = 0;
                for (j=0; j<SIDE; j=j+1)
                    pop = pop + commit[r*SIDE+j];
            end
            always @(posedge clk)
                row_macs[r] <= (!rst_n || clear) ? {COUNT_BITS{1'b0}} : pop;
        end
    endgenerate
    integer row;
    always @* begin
        active_count = 0;
        for (row=0; row<SIDE; row=row+1)
            active_count = active_count + row_macs[row];
    end
endmodule
