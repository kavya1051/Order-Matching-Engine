`include "me_defs.vh"

module perf_counters (
    input  wire              clk,
    input  wire              rst,

    // Pulse when new incoming order arrives (strictly resets latency counter)
    input  wire              rx_valid,

    // Pulses from matcher_seq
    input  wire              order_accepted,   // order popped from FIFO (P0)
    input  wire              order_done,       // order fully processed
    input  wire              trade_accepted,   // one trade emitted

    // Snapshot trigger from order_parser (stats_req)
    input  wire              snapshot,

    // Latency input (per-trade, from matcher)
    input  wire [`CYC_W-1:0] trade_latency_in,
    input  wire              trade_lat_valid,

    // Hardware cycle / latency counter (strictly reset on rx_valid)
    output wire [`CYC_W-1:0] cycle_cnt,

    // Snapped counters (stable while STATS packet is serialised)
    output reg  [31:0]       snap_orders,
    output reg  [31:0]       snap_trades,
    output reg  [31:0]       snap_active,

    // Live counters (debug only)
    output wire [31:0]       live_orders,
    output wire [31:0]       live_trades,

    // Extra statistics (not in STATS packet)
    output reg  [31:0]       max_latency,
    output reg  [31:0]       total_latency
);

    // Hardware cycle / latency counter
    reg [`CYC_W-1:0] cycle_cnt_r;
    assign cycle_cnt = cycle_cnt_r;

    // Live counters
    reg [31:0] orders_r;
    reg [31:0] trades_r;
    assign live_orders = orders_r;
    assign live_trades = trades_r;

    // active_cycles: clocks between first order_accepted and latest order_done.
    reg [31:0] active_cycles_r;
    reg        active_running;

endmodule
