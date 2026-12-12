// Independent 4x4 WS/IS experiment. Each row owns one K term. Four
// stationary coefficients per row feed four pipelined partial sums.
// Load only between jobs. The control port ignores loads while draining.
module stationary(
    input wire clk,rst_n,load,is_mode,int16_mode,in_valid,
    input wire [255:0] tile,
    input wire [63:0] vector_in,
    output wire ready,out_valid,
    output wire [127:0] vector_out
);
    reg signed [15:0] coef[0:15];
    reg [63:0] delay[0:2];
    reg [3:0] valid;
    reg wide;
    reg [31:0] psum[0:15];
    assign ready=valid==0;
    assign out_valid=valid[3];
    function signed [15:0] precision_value;
        input [15:0] x;
        input wide_mode;
        begin precision_value=wide_mode ? x : {{8{x[7]}},x[7:0]}; end
    endfunction
    integer r,c;
    always @(posedge clk) begin
        if(!rst_n) valid<=0;
        else begin
            valid<={valid[2:0],in_valid && !(load && ready)};
            if(load && ready) begin
                wide<=int16_mode;
                for(r=0;r<4;r=r+1)
                    for(c=0;c<4;c=c+1)
                        // WS stores B[k,c]. IS stores A[c,k].
                        coef[r*4+c]<=precision_value(is_mode ? tile[16*(c*4+r)+:16]
                                                           : tile[16*(r*4+c)+:16],int16_mode);
            end
            delay[0]<=vector_in;
            delay[1]<=delay[0];
            delay[2]<=delay[1];
        end
    end
    genvar k,j;
    generate for(k=0;k<4;k=k+1) begin: stages
        wire [63:0] data;
        if(k==0) assign data=vector_in;
        else assign data=delay[k-1];
        wire signed [15:0] a=precision_value(data[k*16+:16],wide);
        for(j=0;j<4;j=j+1) begin: columns
            localparam P=k*4+j;
            wire signed [31:0] term=a*coef[P];
            if(k==0) always @(posedge clk) psum[P]<=term;
            else always @(posedge clk) psum[P]<=psum[P-4]+term;
            if(k==3) assign vector_out[32*j+:32]=psum[P];
        end
    end endgenerate
endmodule
