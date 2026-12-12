set target_part "xc7a100tcsg324-1"
set rtl_files   [concat [glob ./rtl/*.v] [glob ./rtl/pipe/*.v]]
set inc_dirs    [list ./rtl ./rtl/pipe]

catch {close_design}
read_verilog $rtl_files
synth_design -top fpga_top -part $target_part -include_dirs $inc_dirs -mode out_of_context
create_clock -period 10.000 -name clk [get_ports clk]

report_utilization
report_timing_summary -max_paths 5
