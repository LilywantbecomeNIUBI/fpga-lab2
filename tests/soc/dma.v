module tb;
    reg clk=0,rst=0,start=0,blocked=0;
    always #5 clk=!clk;
    reg [31:0] src,dst,len;
    wire busy,failed,we,b;
    wire [13:0] idx;
    wire [9:0] target;
    copy_dma dut(clk,rst,start,blocked,src,dst,len,busy,failed,we,idx,target,b);
    task test;
        input [31:0] s,d,l;
        input bad;
        integer i;
        begin
            src=s; dst=d; len=l; start=1;
            @(negedge clk); start=0;
            if (failed!==bad || busy===bad) $fatal(1,"DMA status");
            if (!bad) for(i=0;i<l;i=i+1) begin
                if(!busy || we || idx!==s[15:2]+i) $fatal(1,"read");
                @(negedge clk);
                if(!we || target!==d[11:2]+i || b!==d[12]) $fatal(1,"write");
                @(negedge clk);
            end
            if(busy || we) $fatal(1,"completion");
        end
    endtask
    initial begin
        @(negedge clk);rst=1;
        test('h4000,'h10000,1024,0);
        test('hfffc,'h11ffc,1,0);
        test('hfffc,'h11000,2,1);
        test('h8000,'h10ffc,2,1);
        test('h8000,'h12000,1,1);
        test('h8001,'h11000,2,1);
        test('h8000,'h11000,0,1);
        blocked=1;test('h8000,'h11000,4,1);
        $display("PASS DMA");$finish;
    end
endmodule
