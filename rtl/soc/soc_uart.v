`include "soc.vh"
// Stage 3 stop-and-wait endpoint. PEEK takes an absolute register address,
// so changes in status never move the upload cursor.
module soc_uart #(parameter SIDE=`SOC_PE_SIDE, PACKED=0, FAST=0, parameter integer CLKS_PER_BIT=`SOC_CORE_HZ/`SOC_UART_BAUD,
    parameter integer TX_GAP=60*CLKS_PER_BIT, GAP_CLOCKS=`SOC_CORE_HZ)(
`ifdef SOC_PANEL
    input wire panel_start,panel_cpu,
`endif
    input wire clk,rst_n,rx,output wire tx,output wire [7:0] led,diagnostic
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


    localparam [7:0] ACK=`SOC_CMD_ACK,NAK=`SOC_CMD_NAK;
    wire [7:0] seq_num=req[7:0],cmd=req[15:8];
    wire [31:0] arg=req[47:16];
    reg [31:0] ptr;
    reg [47:0] last_req,last_reply;
    reg cached;
    wire retry=cached && seq_num==last_req[7:0];
    wire running,finished,failed,dma,acc;
    wire [31:0] prediction,value;
    wire burst=cmd==`SOC_CMD_BURST;
    assign led={failed,running,dma,acc,finished ? prediction[3:0] : 4'hf};

    function writable;
        input [31:0] p;
        begin
            writable=p[1:0]==0 && ((p>=`SOC_MODEL_BASE && p<`SOC_MODEL_BASE+`SOC_MODEL_BYTES) ||
                (p>=`SOC_ACT0_BASE && p<`SOC_ACT0_BASE+784));
        end
    endfunction
    function visible;
        input [31:0] p;
        begin
            case(p)
                `SOC_REG_RUN_STATUS,`SOC_REG_RESULT,`SOC_REG_CPU_CYCLES,`SOC_REG_ACC_CYCLES,
                `SOC_REG_MAC_COUNT,`SOC_REG_DMA_CYCLES,`SOC_REG_DMA_WAIT,`SOC_REG_LAYER1,
                `SOC_REG_LAYER2,`SOC_REG_FC,`SOC_REG_KERNEL,
                `SOC_REG_CONFIG,`SOC_REG_OVERLAP,`SOC_REG_MEM_OPS,
                `SOC_REG_MEM_WAIT,`SOC_REG_MAX4_COUNT:visible=1;
                default:visible=p[1:0]==0 && p>=`SOC_REG_LOGITS && p<`SOC_REG_LOGITS+40;
            endcase
        end
    endfunction

    reg [31:0] reject;
    wire [31:0] limit=ptr<`SOC_ACT0_BASE ? `SOC_MODEL_BASE+`SOC_MODEL_BYTES : `SOC_ACT0_BASE+784;
    always @* begin
        reject=0;
        case(cmd)
            `SOC_CMD_PEEK:if(!visible(arg)) reject=`SOC_NAK_ADDR;
            `SOC_CMD_ADDR:if(!writable(arg)) reject=`SOC_NAK_ADDR;
            `SOC_CMD_RUN:if(running) reject=`SOC_NAK_BUSY;
                         else if(arg>1) reject=`SOC_NAK_INVALID;
            `SOC_CMD_WRITE,`SOC_CMD_BURST:
                if(running) reject=`SOC_NAK_BUSY;
                else if(!writable(ptr) || (burst && ptr+{arg[5:0],2'b0}>limit)) reject=`SOC_NAK_ADDR;
            default:reject=`SOC_NAK_INVALID;
        endcase
    end
    wire accept=req_valid && !retry && !reject && !committing;
`ifdef SOC_PANEL
    wire manual=panel_start && !running && !committing && !req_valid;
`else
    wire manual=0;
    wire panel_cpu=0;
`endif
    wire go=(accept && cmd==`SOC_CMD_RUN) || manual;
    wire upload=committing || (accept && cmd==`SOC_CMD_WRITE);
    inference #(.SIDE(SIDE),.PACKED(PACKED),.FAST(FAST)) machine(clk,rst_n,go,manual ? panel_cpu : arg[0],upload,ptr[15:0],
        committing ? burst_word : arg,arg,value,running,finished,failed,dma,acc,prediction);
    wire [47:0] ack={cmd==`SOC_CMD_PEEK ? value : 32'd0,ACK,seq_num};
    wire last_word={1'b0,burst_index}+6'd1==arg[5:0];
    always @(posedge clk) begin
        reply_valid<=0;
        if(!rst_n) begin
            ptr<=0; cached<=0; committing<=0; burst_index<=0;
        end else begin
            if(upload) ptr<=ptr+4;
            if(accept && cmd==`SOC_CMD_ADDR) ptr<=arg;
            if(accept && burst) begin
                committing<=1; burst_index<=0;
            end
            if(committing) begin
                burst_index<=burst_index+1'b1;
                if(last_word) committing<=0;
            end
            if(req_valid && retry) begin
                reply_valid<=1;
                reply<=last_req==req && (!burst || burst_same) ? last_reply :
                    {`SOC_NAK_SEQ,NAK,seq_num};
            end else if(req_valid && reject!=0) begin
                reply_valid<=1;
                reply<={reject,NAK,seq_num};
            end else if((accept && !burst) || (committing && last_word)) begin
                cached<=1; last_req<=req; last_reply<=ack;
                reply<=ack; reply_valid<=1;
            end
        end
    end
endmodule
