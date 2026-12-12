`timescale 1ns/1ps
`include "soc.vh"
module echo_tb;
    localparam integer T = 1000000000 / `SOC_UART_BAUD;
    reg clk = 0, rst_n = 0, rx = 1;
    wire tx;
    wire [7:0] led;
    reg [7:0] probe[0:127];
    integer base;
    always #5 clk = ~clk;
    ego1_led dut(.clk(clk), .rst_n(rst_n), .rx(rx), .tx(tx), .led(led));

    task automatic send(input [7:0] value);
        integer bitpos;
        begin
            rx = 0; #T;
            for (bitpos=0; bitpos<8; bitpos=bitpos+1) begin
                rx = value[bitpos]; #T;
            end
            rx = 1; #T;
        end
    endtask

    task automatic expect_byte(input [7:0] value);
        integer bitpos;
        reg [7:0] data;
        begin
            @(negedge tx); #(T/2);
            if (tx !== 0) $fatal(1,"start");
            for (bitpos=0; bitpos<8; bitpos=bitpos+1) begin
                #T; data[bitpos] = tx;
            end
            #T;
            if (tx !== 1 || data !== value)
                $fatal(1,"packet start %d expected %h got %h",base,value,data);
        end
    endtask

    initial begin
        $readmemh("probe.mem",probe);
        #250 rst_n = 1;
        #1200;
        for (base=0; base<128; base=base+8) begin
            fork
                begin : platform_to_fpga
                    integer i;
                    for (i=base; i<base+8; i=i+1) begin
                        send(8'hca); send(3); send(0); send(probe[i]);
                    end
                end
                begin : fpga_to_platform
                    integer j;
                    for (j=base; j<base+8; j=j+1) begin
                        expect_byte(8'hca); expect_byte(3);
                        expect_byte(probe[j]); expect_byte(probe[j]);
                    end
                end
            join
            #(2*T);
        end
        $display("PASS lab 1 wrapper simulation 128/128");
        $finish;
    end
    initial #50000000 $fatal(1,"timeout");
endmodule
