`include "soc.vh"
module tiny_tb;
    reg clk=0,rst=0,go=0,upload=0;
    wire running,finished,failed,dma,acc;
    reg [31:0] ids;
    wire [31:0] prediction,value;
    integer file,count,i,j,label,s;
    always #5 clk=!clk;
    localparam [15:0] INPUT_BASE=`SOC_ACT0_BASE;
    inference #(.SIDE(8),.PACKED(1)) dut(clk,rst,go,1'b0,upload,INPUT_BASE,ids,
                 32'd0,value,running,finished,failed,dma,acc,prediction);
    initial begin
        file=$fopen("cases.txt","r");
        if(!file || $fscanf(file,"%d",count)!=1) $fatal(1,"case count");
        repeat(6) @(negedge clk); rst=1;
        for(i=0;i<count;i=i+1) begin
            if($fscanf(file,"%h %d",ids,label)!=2) $fatal(1,"case");
            upload=1;
            @(negedge clk); upload=0; go=1;
            @(negedge clk); go=0;
            while(running) begin
                if(dut.cpu.trap || dut.ticks>200000) $fatal(1,"CPU %h",dut.pc);
                @(negedge clk);
            end
            if(finished!==1 || prediction!==label || dut.macs!==2432 ||
               dut.waiting!==228 || dut.transfer!==456) $fatal(1,"result %d %d %d",prediction,dut.macs,dut.waiting);
            for(j=0;j<4;j=j+1) begin
                if($fscanf(file,"%d",s)!=1 || dut.logits[j]!==s)
                    $fatal(1,"case %d score %d got %d expected %d",i,j,$signed(dut.logits[j]),s);
            end
            $display("PASS %h label=%d total=%d attention=%d softmax=%d ffn=%d head=%d array=%d",
                      ids,prediction,dut.ticks,dut.l1,dut.kernel,dut.l2,dut.fc,dut.compute);
        end
        $finish;
    end
endmodule
