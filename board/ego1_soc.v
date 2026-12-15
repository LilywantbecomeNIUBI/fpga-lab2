`include "soc.vh"
module ego1_soc #(parameter SIDE=`SOC_PE_SIDE, PACKED=0, FAST=0, parameter integer BAUD=`SOC_UART_BAUD)(
    input wire clk,rst_n,rx,output wire tx,output wire [7:0] led
);
`ifdef SOC_100
    wire core_clk=clk;
`else
    reg half=0;
    always @(posedge clk) half<=!half;
    wire core_clk;
`ifdef SIMULATION
    assign core_clk=half;
`else
    BUFG divider_buf(.I(half),.O(core_clk));
`endif
`endif
    (* ASYNC_REG="TRUE" *) reg [1:0] reset_sync=0, sync_rx=3;
    always @(posedge clk) begin
        reset_sync<={reset_sync[0],rst_n};
        sync_rx<={sync_rx[0],rx};
    end
    reg run=0;
    always @(posedge core_clk) run<=reset_sync[1];
    wire app_rx,app_tx;
    wire [7:0] diagnostic;
    wire [3:0] keys;
    wire [7:0] buttons;
    wire [31:0] switches;
`ifdef SOC_PANEL
    localparam KEYBOARD=1;
    wire [3:0] cols=0;
    wire [7:0] segments;
    wire [7:0] digit=8'h01;
    wire panel_start,panel_cpu,panel_reset;
    soc_panel panel(core_clk,run,buttons,switches[0],keys,led,
                    panel_start,panel_cpu,panel_reset,segments);
`else
    localparam KEYBOARD=0;
    wire [3:0] cols=4'hf;
    wire [7:0] segments=0,digit=0;
`endif
    remote_fpga #(.HAS_KEYBOARD(KEYBOARD),.UART_ENABLE(1),.CLK_FREQ(`SOC_CLK_HZ),.UART_BPS(BAUD)) platform(
        .sys_clk(clk),.sys_rst_n(reset_sync[1]),.uart_rx(sync_rx[1]),.uart_tx(tx),
        .remote_uart_rx(app_rx),.remote_uart_tx(app_tx),.keyboard_col(cols),
        .led({16'd0,diagnostic,led}),.seg_segment(segments),.seg_bit(digit),
        .keyboard_row(keys),.switch(switches),.button(buttons));
    soc_uart #(.SIDE(SIDE),.PACKED(PACKED),.FAST(FAST),.CLKS_PER_BIT(`SOC_CORE_HZ/BAUD)) endpoint(
`ifdef SOC_PANEL
        .panel_start(panel_start),.panel_cpu(panel_cpu),.rst_n(run && !panel_reset),
`else
        .rst_n(run),
`endif
        .clk(core_clk),.rx(app_rx),.tx(app_tx),.led(led),.diagnostic(diagnostic));
endmodule
