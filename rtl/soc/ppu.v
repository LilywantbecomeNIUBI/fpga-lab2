// C index is local to a strip of at most two output rows. Address by
// pixel/channel, not arrival order: N=16 arrives in separate column tiles.
module ppu(
    input wire clk,rst_n,load_bias,
    input wire [3:0] channel,
    input wire [31:0] wd,ctrl,
    input wire [15:0] dst,
    input wire valid,input wire [9:0] ca,input wire [31:0] cd,
    output wire pending,output reg we,output reg [15:0] addr,output reg [7:0] data
);
    reg [31:0] bias[0:15];
    reg [7:0] maxima[0:127];
    reg [3:0] v;
    reg [9:0] idx;
    reg [31:0] raw,b,biased;
    reg [7:0] pixel;
    reg [3:0] ch;
    reg [9:0] flat;
    reg [6:0] slot;
    reg first,emit,keep;
    reg [15:0] dest;
    reg [7:0] clipped;
    wire [7:0] width=ctrl[23:16];
    wire lower=pixel>=width;
    wire [7:0] col=lower ? pixel-width : pixel;
    wire [7:0] pool_idx=ctrl[10] ? {col[4:1],ch} : {col[5:1],ch[2:0]};
    // Match the reference's wrapping INT32 rounding add, even at INT_MAX.
    reg [31:0] half;
    wire [31:0] scaled=biased >> ctrl[4:0];
    wire [7:0] best=first || clipped>maxima[slot] ? clipped : maxima[slot];
    assign pending=|v || we;
    always @(posedge clk) begin
        if(load_bias) bias[channel]<=wd;
        v<=rst_n ? {v[2:0],valid} : 0;
        raw<=cd; idx<=ca;
        b<=bias[{ctrl[10] && ca[3],ca[2:0]}];
        half<=(32'd1 << ctrl[4:0]) >> 1;
        biased<=raw+b+half;
        pixel<=ctrl[10] ? idx[9:4] : idx[9:3];
        ch<={ctrl[10] && idx[3],idx[2:0]};
        flat<=idx;
        clipped<=biased[31] ? 0 : |scaled[31:7] ? 127 : scaled[6:0];
        first<=!ctrl[9] || (!lower && !col[0]);
        emit<=!ctrl[9] || (lower && col[0]);
        keep<=ctrl[9] && !(width[0] && col==width-1);
        slot<=pool_idx[6:0];
        dest<=dst+(ctrl[9] ? pool_idx : flat);
        if(v[2] && keep) maxima[slot]<=best;
        we<=rst_n && v[2] && emit;
        data<=best; addr<=dest;
    end
endmodule
