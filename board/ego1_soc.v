`include "soc.vh"
module ego1_soc #(parameter integer BAUD=`SOC_UART_BAUD)(
    input wire clk,rst_n,rx,output wire tx,output wire [7:0] led
);
    reg half=0;
    always @(posedge clk) half<=!half;
    wire core_clk;
`ifdef SIMULATION
    assign core_clk=half;
`else
    BUFG divider_buf(.I(half),.O(core_clk));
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
    remote_fpga #(.HAS_KEYBOARD(0),.UART_ENABLE(1),.CLK_FREQ(`SOC_CLK_HZ),.UART_BPS(BAUD)) platform(
        .sys_clk(clk),.sys_rst_n(reset_sync[1]),.uart_rx(sync_rx[1]),.uart_tx(tx),
        .remote_uart_rx(app_rx),.remote_uart_tx(app_tx),.keyboard_col(4'hf),
        .led({16'd0,diagnostic,led}),.seg_segment(8'd0),.seg_bit(8'd0),
        .keyboard_row(),.switch(),.button());
    soc_uart #(.CLKS_PER_BIT(`SOC_CORE_HZ/BAUD)) endpoint(
        .clk(core_clk),.rst_n(run),.rx(app_rx),.tx(app_tx),.led(led),.diagnostic(diagnostic));
endmodule
