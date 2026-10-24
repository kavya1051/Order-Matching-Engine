`include "me_defs.vh"

module order_parser (
    input  wire              clk,
    input  wire              rst,

    // Byte stream from uart_rx
    input  wire              byte_valid,
    input  wire [7:0]        byte_data,

    // Cycle counter for arrival stamping (from perf_counters)
    input  wire [`CYC_W-1:0] arrival_cycle,

    // Parsed order outputs (1-cycle pulse on order_valid)
    output reg               order_valid,
    output reg               order_side,
    output reg  [`ID_W-1:0]  order_id,
    output reg  [`PRICE_W-1:0] order_price,
    output reg  [`QTY_W-1:0]  order_qty,
    output reg  [`TS_W-1:0]   order_ts,
    output reg  [`CYC_W-1:0]  order_arrival,

    // Stats request (1-cycle pulse)
    output reg               stats_req,

    // Error outputs (1-cycle pulse on err_valid)
    output reg               err_valid,
    output reg  [3:0]        err_code,
    output reg  [`ID_W-1:0]  err_id
);

endmodule