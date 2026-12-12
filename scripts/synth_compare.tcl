# =============================================================================
# File        : scripts/synth_compare.tcl
# Project     : FPGA Order Matching Engine — Comparative Synthesis
# Purpose     : Synthesizes both Sequential (ENGINE_SEL=0) and Pipelined
#               (ENGINE_SEL=1) engines out-of-context to benchmark and compare
#               LUT utilization, Flip-Flop count, BRAMs, WNS, and Fmax.
# Usage       : vivado -mode batch -source scripts/synth_compare.tcl
# =============================================================================

set target_part "xc7a35tcpg236-1"
set rtl_files   [concat [glob ./rtl/*.v] [glob ./rtl/pipe/*.v]]
set inc_dirs    [list ./rtl ./rtl/pipe]

file mkdir ./reports

# -----------------------------------------------------------------------------
# Function to synthesize and extract metrics
# -----------------------------------------------------------------------------
proc evaluate_engine {name engine_sel part files incs} {
    puts "========================================================================"
    puts "  Synthesizing $name (ENGINE_SEL = $engine_sel)..."
    puts "========================================================================"
    
    # Close any open design
    catch {close_design}
    catch {close_project}

    read_verilog $files
    
    # Synthesize out-of-context top module with parameter override
    synth_design -top fpga_top \
                 -part $part \
                 -generic "ENGINE_SEL=$engine_sel" \
                 -generic "FORWARDING=1" \
                 -include_dirs $incs \
                 -mode out_of_context

    # Create virtual 100 MHz clock for timing closure analysis
    create_clock -period 10.000 -name clk [get_ports clk]

    # Extract utilization
    set luts [get_property SLICE_LUTS [get_design]]
    set ffs  [get_property SLICE_REGISTERS [get_design]]

    # Timing analysis
    set timing_paths [get_timing_paths -max_paths 1 -setup]
    if {[llength $timing_paths] > 0} {
        set wns [get_property SLACK [lindex $timing_paths 0]]
    } else {
        set wns 0.0
    }

    if {$wns < 0} {
        set fmax [expr {1000.0 / (10.0 - $wns)}]
    } else {
        set fmax [expr {1000.0 / (10.0 - $wns)}]
    }

    puts "\n--- $name Synthesis Summary ---"
    puts "  Slice LUTs : $luts"
    puts "  Slice FFs  : $ffs"
    puts "  WNS @ 10ns : $wns ns"
    puts "  Est Fmax   : [format "%.2f" $fmax] MHz\n"

    return [list $luts $ffs $wns $fmax]
}

# 1. Run Sequential Engine
set seq_metrics [evaluate_engine "Sequential Engine" 0 $target_part $rtl_files $inc_dirs]

# 2. Run Pipelined Engine
set pipe_metrics [evaluate_engine "Pipelined Engine" 1 $target_part $rtl_files $inc_dirs]

# -----------------------------------------------------------------------------
# Format Comparative Summary Report
# -----------------------------------------------------------------------------
set rpt_file "./reports/resource_timing_comparison.rpt"
set fp [open $rpt_file "w"]

puts $fp "================================================================================"
puts $fp "  FPGA ORDER MATCHING ENGINE — RESOURCE & TIMING COMPARISON"
puts $fp "  Target Part: $target_part (Artix-7) | Clock Period: 10.000 ns (100.0 MHz)"
puts $fp "================================================================================"
puts $fp [format "%-24s | %-12s | %-12s | %-12s | %-12s" "Architecture" "Slice LUTs" "Slice FFs" "WNS (ns)" "Fmax (MHz)"]
puts $fp "-------------------------+--------------+--------------+--------------+--------------"
puts $fp [format "%-24s | %-12s | %-12s | %-12.3f | %-12.2f" \
         "Sequential Baseline" \
         [lindex $seq_metrics 0] \
         [lindex $seq_metrics 1] \
         [lindex $seq_metrics 2] \
         [lindex $seq_metrics 3]]
puts $fp [format "%-24s | %-12s | %-12s | %-12.3f | %-12.2f" \
         "Pipelined Goal Engine" \
         [lindex $pipe_metrics 0] \
         [lindex $pipe_metrics 1] \
         [lindex $pipe_metrics 2] \
         [lindex $pipe_metrics 3]]
puts $fp "================================================================================"

close $fp

puts "\nComparative report successfully written to: $rpt_file"
