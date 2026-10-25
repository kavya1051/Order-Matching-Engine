// =============================================================================
// File        : trade_output.v
// Project     : FPGA Order Matching Engine — Pipelined Architecture
// Purpose     : Serialises TRADE, ERROR, STATS, and STATS_EXT packets onto uart_tx.
//               Priority: TRADE > ERROR > STATS -> STATS_EXT.
//               Includes an 8-entry error FIFO to prevent error drops during bursts.
//               Discards trade packets over UART while bench_running is active.
//
// Packet formats (all multi-byte fields big-endian):
//   TRADE (12 bytes):
//     B0    0x55 header
//     B1-2  buy_order_id
//     B3-4  sell_order_id
//     B5-6  trade_price
//     B7-8  trade_qty
//     B9-10 latency_cycles (saturated 16-bit)
//     B11   XOR checksum of bytes 1..10
//
//   STATS (14 bytes):
//     B0    0x66 header
//     B1-4  orders_processed (32-bit)
//     B5-8  trades_executed  (32-bit)
//     B9-12 active_cycles    (32-bit)
//     B13   XOR checksum of bytes 1..12
//
//   STATS_EXT (16 bytes, sent right after STATS):
//     B0    0x67 header
//     B1-2  min_latency      (16-bit)
//     B3-4  max_latency      (16-bit)
//     B5-8  sum_latency      (32-bit)
//     B9-10 fifo_hwm         (16-bit)
//     B11-12 overflow_count  (16-bit)
//     B13-14 dropped_errors  (16-bit)
//     B15   XOR checksum of bytes 1..14
//
//   ERROR (5 bytes):
//     B0    0xEE header
//     B1    error_code (lower 4 bits, zero-extended)
//     B2-3  order_id
//     B4    XOR checksum of bytes 1..3
// =============================================================================

`timescale 1ns / 1ps
`include "me_defs.vh"

module trade_output (
    input  wire              clk,
    input  wire              rst,

    // Trade source
    input  wire              trade_valid,
    output reg               trade_ready,
    input  wire [`ID_W-1:0]  trade_buy_id,
    input  wire [`ID_W-1:0]  trade_sell_id,
    input  wire [`PRICE_W-1:0] trade_price,
    input  wire [`QTY_W-1:0] trade_qty,
    input  wire [15:0]       trade_latency,

    // Error source
    input  wire              err_valid,
    input  wire [3:0]        err_code,
    input  wire [`ID_W-1:0]  err_id,
    output wire              dropped_err_pulse,

    // Stats source
    input  wire              stats_req,
    input  wire [31:0]       snap_orders,
    input  wire [31:0]       snap_trades,
    input  wire [31:0]       snap_active,

    // Extended Stats source
    input  wire [15:0]       snap_min_latency,
    input  wire [15:0]       snap_max_latency,
    input  wire [31:0]       snap_sum_latency,
    input  wire [15:0]       snap_fifo_hwm,
    input  wire [15:0]       snap_overflow_cnt,
    input  wire [15:0]       snap_dropped_errors,

    // Benchmark control
    input  wire              bench_running,

    // UART TX
    output reg               tx_valid,
    output reg  [7:0]        tx_data,
    input  wire              tx_ready
);

     // Error FIFO (depth 8)
    wire [19:0] err_fifo_wr_data = {err_code, err_id};
    wire [19:0] err_fifo_rd_data;
    wire        err_fifo_full;
    wire        err_fifo_empty;
    reg         err_fifo_rd_en;

    assign dropped_err_pulse = err_valid && err_fifo_full;

    sync_fifo #(
        .WIDTH (20),
        .DEPTH (8),
        .ADDR_W(3)
    ) u_err_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (err_valid && !err_fifo_full),
        .wr_data (err_fifo_wr_data),
        .full    (err_fifo_full),
        .rd_en   (err_fifo_rd_en),
        .rd_data (err_fifo_rd_data),
        .empty   (err_fifo_empty),
        .count   (),
        .overflow()
    );

    wire [3:0]       current_err_code = err_fifo_rd_data[19:16];
    wire [`ID_W-1:0] current_err_id   = err_fifo_rd_data[15:0];

endmodule