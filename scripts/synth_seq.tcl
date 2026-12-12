# =============================================================================
# File        : scripts/synth_seq.tcl
# Project     : FPGA Order Matching Engine — Synthesis of Sequential Engine
# Target      : Digilent Basys 3 (XC7A35T-CPG236-1) / Nexys A7 (XC7A100T-CSG324-1)
# =============================================================================

set target_part "xc7a35tcpg236-1"
set rtl_files   [concat [glob ./rtl/*.v] [glob ./rtl/pipe/*.v]]
set inc_dirs    [list ./rtl ./rtl/pipe]

file mkdir ./reports

catch {close_design}
read_verilog $rtl_files
synth_design -top fpga_top -part $target_part -generic "ENGINE_SEL=0" -include_dirs $inc_dirs
create_clock -period 10.000 -name clk [get_ports clk]

report_utilization -file ./reports/synth_seq_utilization.rpt
report_timing_summary -file ./reports/synth_seq_timing.rpt
