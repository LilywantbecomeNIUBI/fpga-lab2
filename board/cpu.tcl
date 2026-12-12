read_verilog rv32_core.v
synth_design -mode out_of_context -top rv32_core -part xc7a35tcsg324-1
create_clock -period 10.000 [get_ports clk]
set_input_delay -clock clk 1.0 [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay -clock clk 1.0 [all_outputs]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file cpu_timing.rpt
report_utilization -file cpu_utilization.rpt
