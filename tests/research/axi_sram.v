`timescale 1ns/1ps
module tb;
    reg clk=0,rst_n=0;
    always #10 clk=!clk;
    reg [31:0] base;
    reg [7:0] len;
    reg [2:0] size=2;
    reg [1:0] burst=1;
    reg ar=0,rr=0,wr=0;
    wire arready,last,rv,init_ready,ce,oe,we;
    wire [1:0] resp;
    wire [31:0] data;
    wire [16:0] addr;
    wire [15:0] dq;
    reg [16:0] wa;
    reg [15:0] wd;
    axi_sram dut(clk,rst_n,base,len,size,burst,ar,arready,data,resp,last,rv,rr,
                 wr,init_ready,wa,wd,addr,dq,ce,oe,we);
    reg [15:0] mem[0:131071];
    assign #(12,12,4) dq=(!ce && !oe && we) ? mem[addr] : 16'hzzzz;
    always @(posedge we) if(!ce) mem[addr]=dq;
    integer t=0,i,single_time,burst_time,start_at;
    always @(posedge clk) begin
        t<=t+1;
        if(t>12000 || (!oe && !we)) $fatal(1,"timeout or bus conflict");
    end
    task preload;
        input [16:0] address;
        begin
            while(!init_ready) @(negedge clk);
            wa=address;wd=address[15:0]^16'h87cd;wr=1;
            @(negedge clk);wr=0;
        end
    endtask
    task read;
        input [31:0] a;
        input integer count,err,stall;
        integer n;
        reg [31:0] expected;
        reg [34:0] hold;
        begin
            while(!arready) @(negedge clk);
            base=a;len=count-1;ar=1;
            @(negedge clk);ar=0;
            for(n=0;n<count;n=n+1) begin
                while(!rv) @(negedge clk);
                if(err) expected=0;
                else expected={mem[a/2+2*n+1],mem[a/2+2*n]};
                if(data!==expected || last!==(n==count-1) || resp!==err[1:0])
                    $fatal(1,"beat %d expected %h got %h resp %h last %b",n,expected,data,resp,last);
                hold={data,resp,last};
                if(stall) repeat(n%4) begin
                    @(negedge clk);
                    if(!rv || arready || hold!=={data,resp,last}) $fatal(1,"unstable R");
                end
                rr=1;
                @(negedge clk);rr=0;
            end
            if(!arready || rv) $fatal(1,"complete");
        end
    endtask
    initial begin
        repeat(3) @(negedge clk);rst_n=1;
        for(i=0;i<512;i=i+1) preload(i);
        preload(131070);preload(131071);
        while(!init_ready) @(negedge clk);
        start_at=t;
        for(i=0;i<256;i=i+1) read(i*4,1,0,0);
        single_time=t-start_at;
        start_at=t;
        read(0,256,0,0);burst_time=t-start_at;
        read(0,256,0,1);
        read('h3fffc,1,0,1);
        read('hffc,2,3,1);
        read('h40000,1,3,0);
        read(2,4,3,1);
        size=1;read(0,2,3,1);
        size=2;burst=0;read(0,2,3,1);
        if(single_time!=1024 || burst_time!=769) $fatal(1,"timing");
        $display("PASS AXI INCR async SRAM 256 beats single=%d burst=%d",single_time,burst_time);
        $finish;
    end
endmodule
