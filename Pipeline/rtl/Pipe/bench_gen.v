`timescale 1ns / 1ps
`include "me_defs.vh"

module bench_gen #(
    parameter ID_W      = 16,
    parameter PRICE_W   = 16,
    parameter QTY_W     = 16,
    parameter TS_W      = 16,
    parameter CYC_W     = 32,
    parameter MID_PRICE = 16'd100
) (
    input  wire                 clk,
    input  wire                 rst,
    input  wire [CYC_W-1:0]     cycle_cnt,

    // Benchmark control from order_parser
    input  wire                 start,
    input  wire [15:0]          count,
    input  wire [15:0]          seed,
    input  wire [15:0]          span,

    // Input FIFO write interface
    input  wire                 fifo_full,
    output reg                  fifo_wr_en,
    output reg                  ord_side,
    output reg  [ID_W-1:0]      ord_id,
    output reg  [PRICE_W-1:0]   ord_price,
    output reg  [QTY_W-1:0]     ord_qty,
    output reg  [TS_W-1:0]      ord_ts,
    output reg  [CYC_W-1:0]     ord_arrival_cycle,

    // Engine status input
    input  wire                 engine_busy,
    input  wire                 fifo_empty,

    // Benchmark status and completion trigger
    output reg                  bench_running,
    output reg                  bench_done_stats_req
);

// States
    localparam S_IDLE        = 2'd0;
    localparam S_INJECT      = 2'd1;
    localparam S_WAIT_DRAIN  = 2'd2;
    localparam S_DONE_PULSE  = 2'd3;

    reg [1:0]  state;
    reg [15:0] lfsr;
    reg [15:0] total_orders;
    reg [15:0] injected_count;
    reg [15:0] current_span;
    reg [3:0]  idle_wait_cnt;

    // 16-bit Fibonacci LFSR taps: x^16 + x^14 + x^13 + x^11 + 1
    wire feedback = lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10];
    wire [15:0] lfsr_next = {lfsr[14:0], feedback};

    // Combinational field calculation from LFSR
    wire        calc_side  = lfsr[0];
    wire [15:0] calc_qty   = {12'd0, lfsr[4:1]} + 16'd1; // 1..16
    wire [15:0] price_offset = {13'd0, lfsr[7:5]};
    wire [15:0] calc_price = (current_span == 0) ? MID_PRICE : (MID_PRICE - current_span + price_offset);

endmodule