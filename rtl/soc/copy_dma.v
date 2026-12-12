// One word per two clocks: issue synchronous read, then commit to A/B.
// Length in words. Neither endpoint may wrap across its window.
`include "soc.vh"
module copy_dma(
    input wire clk,rst_n,start,block_access,
    input wire [31:0] src,dst,words,
    output reg busy,failed,writing,
    output reg [13:0] index,
    output reg [9:0] target,
    output reg bank_b
);
    reg [10:0] left;
    wire bad = block_access || words==0 || words>1024 ||
        src<`SOC_DMEM_BASE || src>=`SOC_A_BASE || |src[1:0] || |dst[1:0] ||
        (dst[31:12]!=(`SOC_A_BASE>>12) && dst[31:12]!=(`SOC_B_BASE>>12)) ||
        {1'b0,src[15:2]}+words[10:0]>16384 || {1'b0,dst[11:2]}+words[10:0]>1024;
    always @(posedge clk) begin
        if (!rst_n) begin
            busy<=0; failed<=0; writing<=0;
        end else if (busy) begin
            writing<=!writing;
            if (writing) begin
                index<=index+1'b1;
                target<=target+1'b1;
                left<=left-1'b1;
                if (left==1) busy<=0;
            end
        end else if (start) begin
            failed<=bad;
            busy<=!bad;
            index<=src[15:2];
            target<=dst[11:2];
            bank_b<=dst[31:12]==(`SOC_B_BASE>>12);
            left<=words[10:0];
        end
    end
endmodule
