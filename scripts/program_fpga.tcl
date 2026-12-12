# =============================================================================
# File        : scripts/program_fpga.tcl
# Project     : FPGA Low-Latency Order Matching Engine — Minimum System
# Target      : Digilent Nexys A7-100T (Artix-7 XC7A100T-1CSG324C)
# Tool        : Vivado Hardware Manager (Batch Mode)
#
# Usage:
#   vivado -mode batch -source scripts/program_fpga.tcl
# =============================================================================

puts "========================================================================"
puts "  FPGA Order Matching Engine — Hardware Programmer"
puts "========================================================================"

set bitstream_file "./fpga_top.bit"

if {![file exists $bitstream_file]} {
    puts "[ERROR] Bitstream file '$bitstream_file' not found."
    puts "        Please run 'build_bitstream.bat' first."
    exit 1
}

puts "Connecting to Vivado Hardware Server (localhost:3121)..."
open_hw_manager
connect_hw_server -url localhost:3121 -allow_non_jtag
open_hw_target

# Detect connected FPGA device
set target_device [lindex [get_hw_devices xc7a100t_0] 0]
if {$target_device == ""} {
    set target_device [lindex [get_hw_devices] 0]
}

if {$target_device == ""} {
    puts "[ERROR] No compatible FPGA device detected on JTAG chain."
    puts "        Check that the Nexys A7 USB cable is plugged in and power is ON."
    close_hw_manager
    exit 1
}

puts "Detected Target Device : $target_device"
puts "Programming bitstream  : $bitstream_file"

set_property PROGRAM.FILE $bitstream_file $target_device
program_hw_devices $target_device
refresh_hw_device $target_device

puts "\n========================================================================"
puts "  PROGRAMMING SUCCESSFUL!"
puts "  Nexys A7-100T is now running the hardware matching engine."
puts "  Visual check:"
puts "    - LED 7 (leftmost) should blink at ~6 Hz (heartbeat)."
puts "    - LED 3 & 2 should be OFF (BUY and SELL books empty)."
puts "    - LED 4 should be OFF (no errors)."
puts "========================================================================"

close_hw_manager
