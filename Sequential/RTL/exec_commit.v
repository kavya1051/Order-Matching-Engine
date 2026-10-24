`include "me_defs.vh"

module exec_commit (
    input  wire                  clk,
    input  wire                  rst,

    // Trigger
    input  wire                  start,

    // Incoming order fields
    input  wire                  inc_side,
    input  wire [`ID_W-1:0]      inc_id,
    input  wire [`QTY_W-1:0]     inc_remaining,

    // Best resting order from order_book (already latched in matcher)
    input  wire [`BIDX_W-1:0]    res_idx,
    input  wire [`ID_W-1:0]      res_id,
    input  wire [`PRICE_W-1:0]   res_price,
    input  wire [`QTY_W-1:0]     res_qty,

    // Results (valid 1 cycle after start, held until next start)
    output reg                   done,
    output reg  [`QTY_W-1:0]     trade_qty,
    output reg  [`QTY_W-1:0]     new_inc_remaining,
    output reg  [`QTY_W-1:0]     new_res_qty,
    output reg  [`ID_W-1:0]      trade_buy_id,
    output reg  [`ID_W-1:0]      trade_sell_id,
    output reg  [`PRICE_W-1:0]   trade_price,
    output reg  [`BIDX_W-1:0]    upd_idx,
    output reg  [`QTY_W-1:0]     upd_qty
);

endmodule