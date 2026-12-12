# =============================================================================
# File        : nexys_a7_100t.xdc
# Project     : FPGA Order Matching Engine — Pipelined Architecture
# Target      : Digilent Nexys A7-100T (Artix-7 XC7A100T-1CSG324C)
# Tool        : Vivado 2020.2+
#
# Top-level ports:
#   clk, btn_rst_n, btn_book_rst, btn_stall, sw[15:0], uart_rx_pin, uart_tx_pin,
#   led[15:0], seg[6:0], dp, an[7:0]
# =============================================================================

# -----------------------------------------------------------------------------
# Clock — Nexys A7 onboard 100 MHz oscillator (pin E3, LVCMOS33)
# -----------------------------------------------------------------------------
set_property PACKAGE_PIN E3 [get_ports clk]
set_property IOSTANDARD  LVCMOS33 [get_ports clk]
create_clock -name sys_clk -period 10.000 -waveform {0.000 5.000} [get_ports clk]

# -----------------------------------------------------------------------------
# Push Buttons
#   CPU_RESETN   (C12, active-low)  -> btn_rst_n (full system reset)
#   btnC (Center, N17, active-high) -> btn_book_rst (empty order book only)
#   btnD (Down,   P18, active-high) -> btn_stall (hardware stall/pause)
# -----------------------------------------------------------------------------
set_property PACKAGE_PIN C12 [get_ports btn_rst_n]
set_property IOSTANDARD  LVCMOS33 [get_ports btn_rst_n]
set_false_path -from [get_ports btn_rst_n]

set_property PACKAGE_PIN N17 [get_ports btn_book_rst]
set_property IOSTANDARD  LVCMOS33 [get_ports btn_book_rst]
set_false_path -from [get_ports btn_book_rst]

set_property PACKAGE_PIN P18 [get_ports btn_stall]
set_property IOSTANDARD  LVCMOS33 [get_ports btn_stall]
set_false_path -from [get_ports btn_stall]

# -----------------------------------------------------------------------------
# Switches — sw[15:0] (LVCMOS33)
#   sw[9:0]  : Batch selection (mapped to batches 0..9)
#   sw[14:10]: Extended batches (smoke, sweeps, bursts, all)
#   sw[15]   : Hardware STALL switch (1 = Stalled, 0 = Active)
# -----------------------------------------------------------------------------
set_property PACKAGE_PIN J15 [get_ports {sw[0]}]
set_property PACKAGE_PIN L16 [get_ports {sw[1]}]
set_property PACKAGE_PIN M13 [get_ports {sw[2]}]
set_property PACKAGE_PIN R15 [get_ports {sw[3]}]
set_property PACKAGE_PIN R17 [get_ports {sw[4]}]
set_property PACKAGE_PIN T18 [get_ports {sw[5]}]
set_property PACKAGE_PIN U18 [get_ports {sw[6]}]
set_property PACKAGE_PIN R13 [get_ports {sw[7]}]
set_property PACKAGE_PIN T8  [get_ports {sw[8]}]
set_property PACKAGE_PIN U8  [get_ports {sw[9]}]
set_property PACKAGE_PIN R16 [get_ports {sw[10]}]
set_property PACKAGE_PIN T13 [get_ports {sw[11]}]
set_property PACKAGE_PIN H6  [get_ports {sw[12]}]
set_property PACKAGE_PIN U12 [get_ports {sw[13]}]
set_property PACKAGE_PIN U11 [get_ports {sw[14]}]
set_property PACKAGE_PIN V10 [get_ports {sw[15]}]

set_property IOSTANDARD LVCMOS33 [get_ports {sw[*]}]
set_false_path -from [get_ports {sw[*]}]

# -----------------------------------------------------------------------------
# UART — Nexys A7 USB-UART bridge (Silicon Labs CP2105)
#   UART_TXD_IN  (C4)  — PC -> FPGA (uart_rx_pin)
#   UART_RXD_OUT (D4)  — FPGA -> PC (uart_tx_pin)
# -----------------------------------------------------------------------------
set_property PACKAGE_PIN C4 [get_ports uart_rx_pin]
set_property IOSTANDARD  LVCMOS33 [get_ports uart_rx_pin]

set_property PACKAGE_PIN D4 [get_ports uart_tx_pin]
set_property IOSTANDARD  LVCMOS33 [get_ports uart_tx_pin]

set_false_path -from [get_ports uart_rx_pin]
set_false_path -to   [get_ports uart_tx_pin]

# -----------------------------------------------------------------------------
# LEDs — LD0..LD15 on Nexys A7 (LVCMOS33, all outputs)
#   led[9:0]  = active batch switches (sw[9:0])
#   led[10]   = BUY book non-empty
#   led[11]   = SELL book non-empty
#   led[12]   = FIFO non-empty
#   led[13]   = Heartbeat ~6 Hz
#   led[14]   = Book reset indicator (flashes on book reset button press)
#   led[15]   = STALL indicator (solid ON when engine is stalled)
# -----------------------------------------------------------------------------
set_property PACKAGE_PIN H17 [get_ports {led[0]}]
set_property PACKAGE_PIN K15 [get_ports {led[1]}]
set_property PACKAGE_PIN J13 [get_ports {led[2]}]
set_property PACKAGE_PIN N14 [get_ports {led[3]}]
set_property PACKAGE_PIN R18 [get_ports {led[4]}]
set_property PACKAGE_PIN V17 [get_ports {led[5]}]
set_property PACKAGE_PIN U17 [get_ports {led[6]}]
set_property PACKAGE_PIN U16 [get_ports {led[7]}]
set_property PACKAGE_PIN V16 [get_ports {led[8]}]
set_property PACKAGE_PIN T15 [get_ports {led[9]}]
set_property PACKAGE_PIN U14 [get_ports {led[10]}]
set_property PACKAGE_PIN T16 [get_ports {led[11]}]
set_property PACKAGE_PIN V15 [get_ports {led[12]}]
set_property PACKAGE_PIN V14 [get_ports {led[13]}]
set_property PACKAGE_PIN V12 [get_ports {led[14]}]
set_property PACKAGE_PIN V11 [get_ports {led[15]}]

set_property IOSTANDARD LVCMOS33 [get_ports {led[*]}]
set_false_path -to [get_ports {led[*]}]

# -----------------------------------------------------------------------------
# 7-Segment Display (BCD Trade Value Display)
# Cathodes: ca, cb, cc, cd, ce, cf, cg (active-low)
# Decimal Point: dp (active-low, lights on stall)
# Anodes: an[7:0] (active-low)
# -----------------------------------------------------------------------------
set_property PACKAGE_PIN T10 [get_ports {seg[0]}]
set_property PACKAGE_PIN R10 [get_ports {seg[1]}]
set_property PACKAGE_PIN K16 [get_ports {seg[2]}]
set_property PACKAGE_PIN K13 [get_ports {seg[3]}]
set_property PACKAGE_PIN P15 [get_ports {seg[4]}]
set_property PACKAGE_PIN T11 [get_ports {seg[5]}]
set_property PACKAGE_PIN L18 [get_ports {seg[6]}]

set_property PACKAGE_PIN H15 [get_ports dp]

set_property PACKAGE_PIN J17 [get_ports {an[0]}]
set_property PACKAGE_PIN J18 [get_ports {an[1]}]
set_property PACKAGE_PIN T9  [get_ports {an[2]}]
set_property PACKAGE_PIN J14 [get_ports {an[3]}]
set_property PACKAGE_PIN P14 [get_ports {an[4]}]
set_property PACKAGE_PIN T14 [get_ports {an[5]}]
set_property PACKAGE_PIN K2  [get_ports {an[6]}]
set_property PACKAGE_PIN U13 [get_ports {an[7]}]

set_property IOSTANDARD LVCMOS33 [get_ports {seg[*]}]
set_property IOSTANDARD LVCMOS33 [get_ports dp]
set_property IOSTANDARD LVCMOS33 [get_ports {an[*]}]

set_false_path -to [get_ports {seg[*]}]
set_false_path -to [get_ports dp]
set_false_path -to [get_ports {an[*]}]

# -----------------------------------------------------------------------------
# Bitstream / configuration settings
# -----------------------------------------------------------------------------
set_property BITSTREAM.GENERAL.COMPRESS      TRUE [current_design]
set_property CONFIG_VOLTAGE                  3.3  [current_design]
set_property CFGBVS                          VCCO [current_design]
