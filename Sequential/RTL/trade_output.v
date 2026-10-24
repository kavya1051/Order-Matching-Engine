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

    // Stats source
    input  wire              stats_req,
    input  wire [31:0]       snap_orders,
    input  wire [31:0]       snap_trades,
    input  wire [31:0]       snap_active,

    // UART TX
    output reg               tx_valid,
    output reg  [7:0]        tx_data,
    input  wire              tx_ready
);

endmodule