// HWC 3x3 valid windows. One or two output rows per descriptor.
// cfg = {stride (pixels), input row pitch (bytes), output width}.
// C=1 or 8 selected by bit 24. len is the number of output pixels.
module windows(
    input wire clk,rst_n,start,blocked,
    input wire [31:0] src,cfg,len,q,
    output wire busy, output reg failed,
    output wire [13:0] index, output reg we,
    output reg [9:0] target, output reg [31:0] data
);
    reg issuing,valid,last,wide;
    // Four adjacent HWC bytes are contiguous for aligned C=8 rows.
    wire aligned=cfg[24] && src[1:0]==0 && cfg[9:8]==0;
    reg [15:0] ptr,origin,line;
    reg [7:0] col,width,pitch,step;
    reg [5:0] span,x;
    reg [1:0] y,sel,pos;
    reg [8:0] left;
    wire [7:0] w=cfg[7:0], p=cfg[15:8], stride=cfg[23:16];
    wire [10:0] delta=cfg[24] ? {stride,3'b0} : stride;
    // Descriptor is written before START. Precompute both products off
    // the issue path, with room for the full unsigned address bound.
    reg [15:0] row_step;
    reg [18:0] row_bytes;
    always @(posedge clk) begin
        row_step<=p*stride;
        row_bytes<=(w-1'b1)*delta;
    end
    wire [18:0] footprint=row_bytes+(cfg[24]?24:3);
    reg checking;
    reg [18:0] extent;
    reg [17:0] limit;
    reg invalid;
    wire bad=blocked || w==0 || w> (cfg[24]?28:127) || !stride ||
        len==0 || (len!=w && len!=2*w) ||
        src<32'hc000 || src>32'hffff;
    reg [15:0] next_line;
    assign busy=checking || issuing || valid || we;
    assign index=ptr[15:2];
    always @(posedge clk) begin
        if(!rst_n) begin
            checking<=0; issuing<=0; valid<=0; we<=0; failed<=0;
        end else begin
            valid<=issuing;
            we<=valid && (wide || pos==3 || last);
            if(we) target<=target+1'b1;
            if(valid && wide) data<=q;
            else if(valid) begin
                if(pos==0) data<=0;
                data[pos*8+:8]<=q[sel*8+:8];
                pos<=pos+1'b1;
            end
            if(start && !busy) begin
                checking<=1; invalid<=bad;
                extent<=footprint;
                limit<={1'b0,src[15:0]}+3*p+(len==w?0:row_step);
                ptr<=src; origin<=src; line<=src; next_line<=src+row_step;
                pitch<=p; step<=delta; width<=w; col<=w;
                wide<=aligned;
                span<=aligned ? 6 : cfg[24] ? 24 : 3;
                left<=len; pos<=0; target<=0; x<=0; y<=0;
            end else if(checking) begin
                checking<=0;
                failed<=invalid || extent>pitch || limit>65536;
                issuing<=!invalid && extent<=pitch && limit<=65536;
            end else if(issuing) begin
                sel<=ptr[1:0];
                last<=left==1 && y==2 && x==span-1;
                ptr<=ptr+(wide ? 4 : 1); x<=x+1'b1;
                if(x==span-1) begin
                    x<=0;
                    if(y!=2) begin
                        y<=y+1'b1; line<=line+pitch; ptr<=line+pitch;
                    end else begin
                        y<=0; left<=left-1'b1;
                        if(left==1) issuing<=0;
                        col<=col==1 ? width : col-1'b1;
                        origin<=col==1 ? next_line : origin+step;
                        line<=col==1 ? next_line : origin+step;
                        ptr<=col==1 ? next_line : origin+step;
                    end
                end
            end
        end
    end
endmodule
