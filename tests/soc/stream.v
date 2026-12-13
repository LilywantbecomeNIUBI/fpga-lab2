`timescale 1ns/1ps
module stream_tb;
    reg clk=0, rst=0, start=0, blocked=0;
    always #5 clk=!clk;
    reg [31:0] src='hc001, cfg='h020903, len=6, q;
    wire busy,failed,we;
    wire [13:0] idx;
    wire [9:0] target;
    wire [31:0] payload;
    windows dma(clk,rst,start,blocked,src,cfg,len,q,busy,failed,idx,we,target,payload);
    integer i,j,b,count=0,offset;
    reg [7:0] want;
    always @(posedge clk) begin
        for(b=0;b<4;b=b+1) q[b*8+:8]<=idx*4+b;
        if(we) begin
            if(target!==count/4) $fatal(1,"target");
            for(j=0;j<4;j=j+1) begin
                offset=1+((count/27)*2+(count%9)/3)*9+((count/9)%3)*2+count%3;
                want=count<54 ? offset : 0;
                if(payload[j*8+:8]!==want) $fatal(1,"window byte %d",count);
                count=count+1;
            end
        end
    end
    task launch;
        input bad;
        begin
            @(negedge clk); start=1;
            @(negedge clk); start=0;
            while(busy) @(negedge clk);
            if(failed!==bad) $fatal(1,"descriptor status");
        end
    endtask

    reg load=0,valid=0;
    reg [3:0] channel;
    reg [9:0] ca;
    reg [31:0] cd;
    wire pending,wr;
    wire [15:0] addr;
    wire [7:0] data;
    reg [7:0] expected[0:7];
    integer outputs=0;
    ppu unit(clk,rst,load,channel,32'd0,32'h00010101,16'he010,
             valid,ca,cd,pending,wr,addr,data);
    always @(posedge clk) if(wr) begin
        if(addr!==16'he010+outputs || data!==expected[outputs])
            $fatal(1,"unpooled value %d",outputs);
        outputs=outputs+1;
    end
    initial begin
        repeat(3) @(negedge clk); rst=1;
        repeat(2) @(negedge clk);
        launch(0);
        if(count!=56) $fatal(1,"tail");
        blocked=1; launch(1);
        blocked=0; src='hfff0; launch(1);
        src='hc000; len=7; launch(1);
        len=6; cfg='h020503;
        repeat(2) @(negedge clk);
        launch(1);
        if(count!=56) $fatal(1,"write on invalid descriptor");
        // All eight channels use zero bias.
        load=1;
        for(i=0;i<8;i=i+1) begin
            channel=i;
            @(negedge clk);
        end
        load=0;
        expected[0]=0; expected[1]=0; expected[2]=1; expected[3]=1;
        expected[4]=127; expected[5]=127; expected[6]=0; expected[7]=0;
        for(i=0;i<8;i=i+1) begin
            ca=i; valid=1;
            case(i)
                0:cd=-1; 1:cd=0; 2:cd=1; 3:cd=2;
                4:cd=253; 5:cd=256; 6:cd='h7fffffff; 7:cd='h80000000;
            endcase
            @(negedge clk);
        end
        valid=0;
        while(pending) @(negedge clk);
        if(outputs!=8) $fatal(1,"count");
        $display("PASS stride, bounds, partial word, bypass, INT32 rounding");
        $finish;
    end
    initial #5000 $fatal(1,"timeout");
endmodule
