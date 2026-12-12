`timescale 1ns/1ps
`include "soc.vh"
module serial_tb #(parameter GAP_BITS=60,SIDE=4,PACKED=0, FAST=0);
  reg clk=0, rst_n=0, rx=1;
  wire tx;
  wire [7:0] led;
  always #5 clk=~clk;
`ifdef BOARD
  // The course wrapper does not propagate its baud to the physical interface.
  defparam dut.platform.rmfp_io_ctrl_inst.UART_BPS = 5000000;
  localparam T=200;
  ego1_soc #(.SIDE(SIDE),.PACKED(PACKED),.FAST(FAST),.BAUD(5000000)) dut(clk,rst_n,rx,tx,led);
`else
  localparam T=100;
  soc_uart #(.SIDE(SIDE),.PACKED(PACKED),.FAST(FAST),.CLKS_PER_BIT(10),.TX_GAP(0)) endpoint(clk,rst_n,rx,tx,led,);
`endif
  task send;
    input [7:0] d;
    integer j;
    begin
      rx=0; #T;
      for(j=0;j<8;j=j+1) begin rx=d[j]; #T; end
      rx=1; #T;
    end
  endtask
  task receive;
    output [7:0] d;
    integer j;
    begin
      @(negedge tx); #(T/2);
      if(tx !== 0) $fatal(1,"start");
      for(j=0;j<8;j=j+1) begin #T; d[j]=tx; end
      #T;
      if(tx !== 1) $fatal(1,"stop");
    end
  endtask
  integer fd,r,i,j,len;
  reg [1095:0] req;
  reg [63:0] resp;
  reg [7:0] b,h,kind,dup;
  initial begin
    fd=$fopen("requests.txt","r");
    if(!fd) $fatal(1,"no requests");
    #270; rst_n=1; #(20*T);
`ifdef SOC_PANEL
    // Hold start, verify edge trigger and exercise reset before the UART job.
    send(8'hca);send(1);send(8'h80);send(0); #(40*T);
    if(dut.endpoint.running!==1) $fatal(1,"button start");
    send(8'hca);send(1);send(0);send(0);
    send(8'hca);send(1);send(8'h80);send(1); #(40*T);
    if(dut.endpoint.running!==0) $fatal(1,"button reset");
    send(8'hca);send(1);send(0);send(1); #(40*T);
    send(8'hca);send(0);send(8'h80);send(0);
    send(8'hca);send(2);send(8'h80);send(0); #(40*T);
    if(!dut.endpoint.running || dut.endpoint.machine.mode!==1) $fatal(1,"keypad mode");
    send(8'hca);send(2);send(0);send(0);
    send(8'hca);send(1);send(8'h80);send(1);
    send(8'hca);send(1);send(0);send(1); #(40*T);
`endif
    r=$fscanf(fd,"%d %h",len,req);
    while(r==2) begin
      fork : watchdog
        begin
        fork
        begin
          for(i=len-1;i>=0;i=i-1) begin
`ifdef BOARD
            send(8'hca);send(3);send(0);
`endif
            send(req[8*i+:8]);
          end
        end
        begin
          for(j=7;j>=0;j=j-1) begin
`ifdef BOARD
            receive(h); receive(kind);
`endif
            receive(b);
`ifdef BOARD
            receive(dup);
            if(h!==8'hca || kind!==3 || b!==dup) $fatal(1,"platform frame");
`endif
            resp[8*j+:8]=b;
          end
        end
        join
        disable watchdog;
        end
        begin #((1500+40*len)*T); $fatal(1,"timeout %h",req); end
      join
      $display("RX %016h",resp);
      if (len==8 && req[47:40]==5 && resp[47:40]==128) begin
`ifdef BOARD
          while (dut.endpoint.running) @(negedge clk);
          if (!dut.endpoint.finished) $fatal(1,"inference failed");
`else
          while (endpoint.running) @(negedge clk);
          if (!endpoint.finished) $fatal(1,"inference failed");
`endif
      end
      #(20*T);
      r=$fscanf(fd,"%d %h",len,req);
    end
`ifdef SOC_PANEL
    if(dut.digit!==1 || (led==9 && dut.segments!==8'h6f) || (led==7 && dut.segments!==7))
        $fatal(1,"segment output");
    $display("PASS panel");
`endif
    $finish;
  end
endmodule
