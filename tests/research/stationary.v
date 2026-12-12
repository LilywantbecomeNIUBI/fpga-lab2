module tb;
    reg clk=0,rst_n=0,load=0,mode,wide,valid=0;
    always #5 clk=!clk;
    reg [255:0] tile;
    reg [63:0] vec;
    wire ready,ov;
    wire [127:0] result;
    stationary dut(clk,rst_n,load,mode,wide,valid,tile,vec,ready,ov,result);
    integer fd,i,j,r,count,n=0;
    reg [127:0] expected[0:3];
    reg [63:0] stream[0:3];
    initial begin
        fd=$fopen("vectors.txt","r");
        if($fscanf(fd,"%d",count)!=1) $fatal(1,"header");
        repeat(3) @(negedge clk);
        rst_n=1;
        for(i=0;i<count;i=i+1) begin
            if(!ready || $fscanf(fd,"%d %d %h",mode,wide,tile)!=3) $fatal(1,"load");
            for(j=0;j<4;j=j+1)
                if($fscanf(fd,"%h %h",stream[j],expected[j])!=2) $fatal(1,"vector");
            load=1;
            @(negedge clk);load=0;
            r=0;
            for(j=0;j<9;j=j+1) begin
                valid=j<4;
                vec=stream[j%4];
                @(negedge clk);
                if(ov!==((j>=3)&&(j<=6))) $fatal(1,"latency");
                if(ov) begin
                    if(result!==expected[r]) $fatal(1,"job %d row %d %h %h",i,r,result,expected[r]);
                    n=n+4; r=r+1;
                end
            end
        end
        $display("PASS WS/IS x INT8/16, %d jobs, %d outputs",count,n);
        $finish;
    end
endmodule
