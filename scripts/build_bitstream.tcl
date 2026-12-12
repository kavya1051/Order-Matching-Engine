# =============================================================================
# File        : scripts/build_bitstream.tcl
# Project     : FPGA Low-Latency Order Matching Engine — Minimum System
# Target      : Digilent Nexys A7-100T (Artix-7 XC7A100T-1CSG324C)
# Tool        : Vivado (Batch Non-Project Mode)
#
# Usage:
#   vivado -mode batch -source scripts/build_bitstream.tcl
# =============================================================================

set top_module    fpga_top
set target_part   xc7a100tcsg324-1
set output_dir    ./vivado_output
set reports_dir   ./vivado_output/reports
set rtl_dir       ./rtl
set xdc_file      ./constraints/nexys_a7_100t.xdc

# Create output directories (clean relative paths avoid space issues)
file mkdir $output_dir
file mkdir $reports_dir

puts "========================================================================"
puts "  FPGA Order Matching Engine — Vivado Bitstream Generation"
puts "  Target Part : $target_part"
puts "  Top Module  : $top_module"
puts "  RTL Path    : $rtl_dir"
puts "  Constraints : $xdc_file"
puts "========================================================================"

# -----------------------------------------------------------------------------
# 1. Read Design Sources and Constraints
# -----------------------------------------------------------------------------
puts "\n[1/6] Reading RTL Sources and Physical Constraints..."
set rtl_files [concat [glob ./rtl/*.v] [glob ./rtl/pipe/*.v]]
foreach f $rtl_files {
    puts "  Adding source: $f"
}
read_verilog $rtl_files
read_xdc $xdc_file

# -----------------------------------------------------------------------------
# 2. Synthesis
# -----------------------------------------------------------------------------
puts "\n[2/6] Running Logic Synthesis (synth_design)..."
synth_design -top $top_module -part $target_part -include_dirs [list $rtl_dir ./rtl/pipe]

write_checkpoint -force "${output_dir}/post_synth.dcp"
report_utilization -file "${reports_dir}/post_synth_utilization.rpt"

# -----------------------------------------------------------------------------
# 3. Logic Optimization
# -----------------------------------------------------------------------------
puts "\n[3/6] Running Logic Optimization (opt_design)..."
opt_design

# -----------------------------------------------------------------------------
# 4. Placement & Physical Optimization
# -----------------------------------------------------------------------------
puts "\n[4/6] Running Placement (place_design & phys_opt_design)..."
place_design
catch { phys_opt_design }
write_checkpoint -force "${output_dir}/post_place.dcp"

# -----------------------------------------------------------------------------
# 5. Routing
# -----------------------------------------------------------------------------
puts "\n[5/6] Running Routing (route_design)..."
route_design
write_checkpoint -force "${output_dir}/post_route.dcp"

# -----------------------------------------------------------------------------
# 6. Implementation Reports & Timing Analysis
# -----------------------------------------------------------------------------
puts "\n[6/6] Generating Implementation Reports..."
report_timing_summary -file "${reports_dir}/timing_summary.rpt" -delay_type min_max -max_paths 10
report_utilization -file "${reports_dir}/utilization.rpt"
report_power -file "${reports_dir}/power.rpt"
report_drc -file "${reports_dir}/drc.rpt"

# Check setup timing slack
set slack [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
puts "------------------------------------------------------------------------"
puts "Timing Analysis Result:"
puts "  Worst Negative Slack (WNS) : $slack ns"
if {$slack < 0.0} {
    puts "  CRITICAL WARNING: Setup timing constraint violated (WNS = $slack ns)!"
} else {
    puts "  SUCCESS: 100 MHz Timing Closure Achieved (WNS = +$slack ns)!"
}
puts "------------------------------------------------------------------------"

# -----------------------------------------------------------------------------
# 7. Write Bitstream
# -----------------------------------------------------------------------------
puts "\n==> Generating Bitstream file: fpga_top.bit..."
write_bitstream -force "${output_dir}/fpga_top.bit"

# Copy bitstream to root workspace for convenience
file copy -force "${output_dir}/fpga_top.bit" "./fpga_top.bit"

puts "========================================================================"
puts "  BITSTREAM BUILD COMPLETE!"
puts "  Bitstream Location: ./fpga_top.bit"
puts "  Timing Report     : ${reports_dir}/timing_summary.rpt"
puts "  Utilization Report: ${reports_dir}/utilization.rpt"
puts "========================================================================"
