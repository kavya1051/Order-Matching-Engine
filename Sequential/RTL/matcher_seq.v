`include "me_defs.vh"

module matcher_seq (
    input  wire              clk,
    input  wire              rst,

    // Cycle counter for latency stamping
    input  wire [`CYC_W-1:0] cycle_cnt,

    // FIFO read interface
    input  wire              fifo_empty,
    output reg               fifo_rd_en,
    input  wire [`FIFO_RECORD_W-1:0] fifo_rd_data,

    // Order book command port (combinational valid, registered fields)
    output wire              ob_cmd_valid,
    input  wire              ob_cmd_ready,
    output reg  [1:0]        ob_cmd_op,
    output reg               ob_cmd_side,
    output reg  [`BIDX_W-1:0] ob_cmd_idx,
    output reg  [`ID_W-1:0]  ob_cmd_id,
    output reg  [`PRICE_W-1:0] ob_cmd_price,
    output reg  [`QTY_W-1:0] ob_cmd_qty,

    // Order book response port
    input  wire              ob_rsp_valid,
    input  wire              ob_rsp_found,
    input  wire              ob_rsp_full,
    input  wire [`BIDX_W-1:0] ob_rsp_idx,
    input  wire [`ID_W-1:0]  ob_rsp_id,
    input  wire [`PRICE_W-1:0] ob_rsp_price,
    input  wire [`QTY_W-1:0] ob_rsp_qty,

    // exec_commit control (interface compatibility)
    output reg               ec_start,
    input  wire              ec_done,
    input  wire [`QTY_W-1:0] ec_trade_qty,
    input  wire [`QTY_W-1:0] ec_new_inc_rem,
    input  wire [`ID_W-1:0]  ec_trade_buy_id,
    input  wire [`ID_W-1:0]  ec_trade_sell_id,
    input  wire [`PRICE_W-1:0] ec_trade_price,
    input  wire [`BIDX_W-1:0] ec_upd_idx,
    input  wire [`QTY_W-1:0] ec_upd_qty,

    // Trade output (wired directly to internal trade registers)
    output wire              trade_valid,
    input  wire              trade_ready,
    output wire [`ID_W-1:0]  trade_buy_id,
    output wire [`ID_W-1:0]  trade_sell_id,
    output wire [`PRICE_W-1:0] trade_price,
    output wire [`QTY_W-1:0] trade_qty,
    output reg  [15:0]       trade_latency,

    // Control / status
    output reg               order_accepted,
    output reg               order_done,
    output reg               trade_accepted,
    output reg               err_valid,
    output reg  [3:0]        err_code,
    output reg  [`ID_W-1:0]  err_id,
    output reg               busy
);

endmodule