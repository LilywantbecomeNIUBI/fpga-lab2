// Registered replacement for the course IP's latch-based sample enable.
module sys_cmd_ctrl(input wire sys_clk,sys_rst_n,enable,
                    input wire [15:0] data_in, output reg sample_en);
    always @(posedge sys_clk)
        if (!sys_rst_n) sample_en <= 1'b0;
        else if (enable && data_in[14:0] == 0) sample_en <= data_in[15];
endmodule
