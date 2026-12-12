`timescale 1ns/1ps
`include "soc.vh"

// Behavioral stand-in only. 4x4x4 GEMM using all four byte lanes. Each k
// samples the memory on one edge, then accumulates on the following edge.
module link_model(
    input wire clk, rst_n, start, accum, clear_chain,
    input wire [31:0] m,k,n,
    output reg busy, done, error,
    output wire [47:0] a_addr,b_addr,
    input wire [31:0] a_data,b_data,
    output wire c_we,
    output wire [9:0] c_addr,
    output wire [31:0] c_data,
    output reg [31:0] cycles,mac_count
);
    integer sums [0:15];
    integer i,j,x,y;
    genvar lane;
    generate for (lane=0; lane<4; lane=lane+1) begin : reads
        assign a_addr[lane*12+:12] = lane*4 + cycles[2:1];
        assign b_addr[lane*12+:12] = cycles[2:1]*4 + lane;
    end endgenerate
    assign c_we = busy && cycles >= 8;
    assign c_addr = cycles - 8;
    assign c_data = sums[c_addr[3:0]];
    always @(posedge clk) begin
        done <= 0;
        error <= 0;
        if (!rst_n) begin
            busy <= 0;
            mac_count <= 0;
            cycles <= 0;
        end else if (start) begin
            if (m != 4 || n != 4 || k != 4)
                error <= 1;
            else begin
                busy <= 1;
                mac_count <= 0;
                cycles <= 0;
                for (i=0;i<16;i=i+1) sums[i] <= 0;
            end
        end else if (busy) begin
            cycles <= cycles + 1;
            if (cycles < 8 && cycles[0]) begin
                for (i=0;i<4;i=i+1)
                    for (j=0;j<4;j=j+1) begin
                        x = $signed(a_data[i*8+:8]);
                        y = $signed(b_data[j*8+:8]);
                        sums[4*i+j] <= sums[4*i+j] + x*y;
                    end
                mac_count <= mac_count + 16;
            end
            if (cycles == 23) begin
                busy <= 0;
                done <= 1;
            end
        end
    end
endmodule

module link_tb;
    parameter integer DIV = 8;
    reg clk=0, rst_n=0, rx=1, hold_busy=0;
    wire tx,start,accum,clear_chain,busy,done,error,c_we;
    wire [31:0] m,k,n,a_data,b_data,c_data,cycles,mac_count;
    wire [9:0] c_addr;
    wire [47:0] a_addr,b_addr;
    integer starts=0;
    always #5 clk = !clk;
    always @(posedge clk) if (start) starts <= starts+1;

    accel_link #(.CLKS_PER_BIT(DIV), .GAP_CLOCKS(32*DIV)) dut(
        .clk(clk), .rst_n(rst_n), .rx(rx), .tx(tx), .start(start),.accum(accum),.clear_chain(clear_chain),
        .m(m), .k(k), .n(n), .busy(busy||hold_busy), .done(done), .error(error),
        .a_addr(a_addr), .b_addr(b_addr), .a_data(a_data), .b_data(b_data),
        .c_we(c_we), .c_addr(c_addr), .c_data(c_data), .cycles(cycles), .mac_count(mac_count));

`ifdef REAL_ARRAY
    os_accel
`else
    link_model
`endif
    accelerator(.clk(clk), .rst_n(rst_n), .start(start),.accum(accum),.clear_chain(clear_chain), .m(m), .k(k), .n(n),
        .busy(busy), .done(done), .error(error), .a_addr(a_addr), .b_addr(b_addr),
        .a_data(a_data), .b_data(b_data), .c_we(c_we), .c_addr(c_addr),
        .c_data(c_data), .cycles(cycles), .mac_count(mac_count));

    // Drive on falling edges. UART bit order on the wire is LSB first.
    task automatic send_bytes(input [1095:0] frame, input integer len, input integer broken);
        integer i,j;
        begin
            @(negedge clk);
            for (i=0;i<len;i=i+1) begin
                rx=0; repeat(DIV) @(negedge clk);
                for (j=0;j<8;j=j+1) begin
                    rx=frame[i*8+j]; repeat(DIV) @(negedge clk);
                end
                rx=!(broken && i==len-1); repeat(DIV) @(negedge clk);
            end
            rx=1;
        end
    endtask

    integer event_no=0;
    task automatic check_reply(input [63:0] expected);
        integer i,j;
        reg [63:0] actual;
        begin
            for (i=0;i<8;i=i+1) begin
                @(negedge tx);
                repeat (DIV/2) @(negedge clk);
                if (tx !== 0) $fatal(1, "bad start");
                for (j=0;j<8;j=j+1) begin
                    repeat (DIV) @(negedge clk);
                    actual[i*8+j]=tx;
                end
                repeat (DIV) @(negedge clk);
                if (tx !== 1) $fatal(1, "bad stop");
            end
            if (expected !== actual)
                $fatal(1,"event %d expected %h got %h",event_no,expected,actual);
            repeat (DIV) @(negedge clk);
        end
    endtask

    reg [1095:0] req;
    reg [63:0] ans;
    integer fd,mode,count;
    initial begin
        repeat (8) @(negedge clk);
        rst_n=1;
        repeat (4) @(negedge clk);
        fd=$fopen("frames.txt","r");
        if (!fd) $fatal(1,"missing transcript");
        while (!$feof(fd)) begin
            count=$fscanf(fd,"%d %h %h\n",mode,req,ans);
            if (count!=3) $fatal(1,"malformed transcript");
            event_no=event_no+1;
            case(mode)
                100: fork
                    send_bytes(req,9+4*req[29:24],0);
                    check_reply(ans);
                join
                101,102: begin
                    send_bytes(req,mode==101 ? 9+4*req[29:24] : 11,0);
                    repeat (130*DIV) begin
                        @(negedge clk);
                        if (tx !== 1) $fatal(1,"bad burst accepted");
                    end
                end
                0: fork
                    send_bytes(req,8,0);
                    check_reply(ans);
                join
                1,2,3: fork
                    send_bytes(req,(mode==2)?3:8,mode==3);
                    repeat(130*DIV) begin
                        @(negedge clk);
                        if (tx !== 1) $fatal(1,"event %d should be ignored",event_no);
                    end
                join
                4: hold_busy = req[0];
                5: begin
                    rst_n=0;
                    repeat(4) @(negedge clk);
                    rst_n=1;
                    repeat(4) @(negedge clk);
                end
                6: if (starts!==req[31:0]) $fatal(1,"duplicated or missed START: %0d",starts);
                default: $fatal(1,"unknown directive");
            endcase
        end
        $fclose(fd);
        $display("PASS serial link: %0d events, %0d starts, %0d clocks/bit",event_no,starts,DIV);
        $finish;
    end
    initial begin
        repeat (150000*DIV) @(posedge clk);
        $fatal(1,"timeout at event %d",event_no);
    end
endmodule
