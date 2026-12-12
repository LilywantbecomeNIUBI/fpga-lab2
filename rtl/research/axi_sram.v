// Independent read-only AXI4 subset. 32-bit aligned INCR, one outstanding,
// fixed ID 0. Local preload is arbitrated only when there is no AR request.
// Asynchronous 16-bit SRAM with one setup, one strobe and one hold cycle.
module axi_sram(
    input wire clk,rst_n,
    input wire [31:0] araddr,input wire [7:0] arlen,
    input wire [2:0] arsize,input wire [1:0] arburst,
    input wire arvalid,output wire arready,
    output reg [31:0] rdata,output reg [1:0] rresp,
    output wire rlast,rvalid,input wire rready,
    input wire init_valid,output wire init_ready,
    input wire [16:0] init_addr,input wire [15:0] init_data,
    output reg [16:0] addr,inout wire [15:0] dq,
    output wire ce_n,oe_n,we_n
);
    localparam IDLE=0,W_SETUP=1,W_PULSE=2,W_HOLD=3,LOW=4,HIGH=5,SEND=6;
    reg [2:0] state;
    reg [7:0] left;
    reg [15:0] word;
    wire writing=state==W_SETUP || state==W_PULSE || state==W_HOLD;
    wire reading=state==LOW || state==HIGH;
    assign dq=writing ? word : 16'hzzzz;
    assign ce_n=!(writing || reading);
    assign oe_n=!reading;
    assign we_n=state!=W_PULSE;
    assign arready=rst_n && state==IDLE;
    assign init_ready=arready && !arvalid;
    assign rvalid=state==SEND;
    assign rlast=left==0;
    wire reject=arsize!=2 || arburst!=1 || |araddr[31:18] || |araddr[1:0] ||
                {1'b0,araddr[11:2]}+{3'b0,arlen}>=1024;
    always @(posedge clk) begin
        if(!rst_n) begin state<=IDLE;left<=0; end
        else case(state)
            IDLE: if(arvalid) begin
                left<=arlen;
                addr<=araddr[17:1];
                rresp<=reject ? 2'b11 : 0;
                rdata<=0;
                state<=reject ? SEND : LOW;
            end else if(init_valid) begin
                addr<=init_addr;
                word<=init_data;
                state<=W_SETUP;
            end
            W_SETUP: state<=W_PULSE;
            W_PULSE: state<=W_HOLD;
            W_HOLD: state<=IDLE;
            LOW: begin rdata[15:0]<=dq; addr<=addr+1'b1; state<=HIGH; end
            HIGH: begin rdata[31:16]<=dq; state<=SEND; end
            SEND: if(rready) begin
                if(rlast) state<=IDLE;
                else begin
                    left<=left-1'b1;
                    addr<=addr+1'b1;
                    if(!rresp) state<=LOW;
                end
            end
            default: state<=IDLE;
        endcase
    end
endmodule
