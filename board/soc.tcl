read_verilog [glob rtl/*.v]
read_verilog [glob ip/*.v]
read_verilog -sv [glob ip/*.sv]
read_xdc ego1.xdc
synth_design -top ego1_soc -part xc7a35tcsg324-1 -include_dirs generated -generic [lindex $argv 0]
opt_design
place_design
phys_opt_design
route_design
if {[get_property SLACK [get_timing_paths -delay_type max -max_paths 1]] < 0} {
    phys_opt_design -directive AggressiveExplore
}
report_timing -max_paths 30 -file slow.rpt
report_clocks -file clocks.rpt
report_timing_summary -report_unconstrained -file timing.rpt
report_utilization -file utilization.rpt
report_utilization -hierarchical -file modules.rpt
report_drc -file drc.rpt
set fp [open dsp.rpt w]
foreach d [get_cells -hier -filter {REF_NAME == DSP48E1}] {
    puts $fp "$d MREG=[get_property MREG $d] PREG=[get_property PREG $d]"
}
close $fp
report_route_status -file route.rpt
foreach mode {max min} {
    set path [get_timing_paths -delay_type $mode -max_paths 1]
    if {![llength $path] || [get_property SLACK $path] < 0} {error "Timing failure: $mode"}
}
if {[llength [get_drc_violations -filter {SEVERITY == Error}]]} {error "DRC errors"}
write_bitstream -force ego1_soc.bit
