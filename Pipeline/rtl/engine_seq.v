`timescale 1ns / 1ps
`include "me_defs.vh"

module engine_seq #(
    parameter ID_W          = `ID_W,
    parameter PRICE_W       = `PRICE_W,
    parameter QTY_W         = `QTY_W,
    parameter TS_W          = `TS_W,
    parameter CYC_W         = `CYC_W,
    parameter BOOK_DEPTH    = `BOOK_DEPTH,
    parameter BIDX_W        = `BIDX_W,
    parameter FIFO_RECORD_W = `FIFO_RECORD_W
) (
    input  wire                 clk,
    input  wire                 rst,
    input  wire [CYC_W-1:0]     cycle_cnt,

    // Order input from input FIFO
    input  wire                 ord_valid,
    output wire                 ord_ready,
    input  wire                 ord_side,
    input  wire [ID_W-1:0]      ord_id,
    input  wire [PRICE_W-1:0]   ord_price,
    input  wire [QTY_W-1:0]     ord_qty,
    input  wire [TS_W-1:0]      ord_ts,
    input  wire [CYC_W-1:0]     ord_arrival_cycle,

    // Trade output to trade FIFO / output
    input  wire                 trade_ready,
    output wire                 trade_valid,
    output wire [ID_W-1:0]      trade_buy_id,
    output wire [ID_W-1:0]      trade_sell_id,
    output wire [PRICE_W-1:0]   trade_price,
    output wire [QTY_W-1:0]     trade_qty,
    output wire [15:0]          trade_latency,

    // Events and control
    output wire                 order_accepted,
    output wire                 order_done,
    output wire                 trade_accepted,
    output wire                 err_valid,
    output wire [3:0]           err_code,
    output wire [ID_W-1:0]      err_id,
    output wire                 busy,

    // Book status
    output wire [BIDX_W:0]      buy_count,
    output wire [BIDX_W:0]      sell_count,
    output wire                 buy_empty,
    output wire                 sell_empty,
    output wire                 buy_full,
    output wire                 sell_full
);

    // Pack order into FIFO record format expected by matcher_seq
    wire [FIFO_RECORD_W-1:0] fifo_rd_data = {ord_arrival_cycle, ord_ts, ord_qty,
                                             ord_price, ord_id, ord_side};
    wire fifo_empty = !ord_valid;
    wire fifo_rd_en;
    assign ord_ready = fifo_rd_en;

    // Order book command/response wires
    wire              ob_cmd_valid;
    wire              ob_cmd_ready;
    wire [1:0]        ob_cmd_op;
    wire              ob_cmd_side;
    wire [BIDX_W-1:0] ob_cmd_idx;
    wire [ID_W-1:0]   ob_cmd_id;
    wire [PRICE_W-1:0] ob_cmd_price;
    wire [QTY_W-1:0]  ob_cmd_qty;

    wire              ob_rsp_valid;
    wire              ob_rsp_found;
    wire              ob_rsp_full;
    wire [BIDX_W-1:0] ob_rsp_idx;
    wire [ID_W-1:0]   ob_rsp_id;
    wire [PRICE_W-1:0] ob_rsp_price;
    wire [QTY_W-1:0]  ob_rsp_qty;

    // exec_commit wires
    wire              ec_start;
    wire              ec_done;
    wire [QTY_W-1:0]  ec_trade_qty;
    wire [QTY_W-1:0]  ec_new_inc_rem;
    wire [ID_W-1:0]   ec_trade_buy_id;
    wire [ID_W-1:0]   ec_trade_sell_id;
    wire [PRICE_W-1:0] ec_trade_price;
    wire [BIDX_W-1:0] ec_upd_idx;
    wire [QTY_W-1:0]  ec_upd_qty;

    // Instantiate order_book
    order_book u_order_book (
        .clk       (clk),
        .rst       (rst),
        .cmd_valid (ob_cmd_valid),
        .cmd_ready (ob_cmd_ready),
        .cmd_op    (ob_cmd_op),
        .cmd_side  (ob_cmd_side),
        .cmd_idx   (ob_cmd_idx),
        .cmd_id    (ob_cmd_id),
        .cmd_price (ob_cmd_price),
        .cmd_qty   (ob_cmd_qty),
        .rsp_valid (ob_rsp_valid),
        .rsp_found (ob_rsp_found),
        .rsp_full  (ob_rsp_full),
        .rsp_idx   (ob_rsp_idx),
        .rsp_id    (ob_rsp_id),
        .rsp_price (ob_rsp_price),
        .rsp_qty   (ob_rsp_qty),
        .buy_count (buy_count),
        .sell_count(sell_count),
        .buy_empty (buy_empty),
        .sell_empty(sell_empty),
        .buy_full  (buy_full),
        .sell_full (sell_full)
    );

    // Instantiate matcher_seq
    matcher_seq u_matcher_seq (
        .clk           (clk),
        .rst           (rst),
        .cycle_cnt     (cycle_cnt),
        .fifo_empty    (fifo_empty),
        .fifo_rd_en    (fifo_rd_en),
        .fifo_rd_data  (fifo_rd_data),
        .ob_cmd_valid  (ob_cmd_valid),
        .ob_cmd_ready  (ob_cmd_ready),
        .ob_cmd_op     (ob_cmd_op),
        .ob_cmd_side   (ob_cmd_side),
        .ob_cmd_idx    (ob_cmd_idx),
        .ob_cmd_id     (ob_cmd_id),
        .ob_cmd_price  (ob_cmd_price),
        .ob_cmd_qty    (ob_cmd_qty),
        .ob_rsp_valid  (ob_rsp_valid),
        .ob_rsp_found  (ob_rsp_found),
        .ob_rsp_full   (ob_rsp_full),
        .ob_rsp_idx    (ob_rsp_idx),
        .ob_rsp_id     (ob_rsp_id),
        .ob_rsp_price  (ob_rsp_price),
        .ob_rsp_qty    (ob_rsp_qty),
        .ec_start      (ec_start),
        .ec_done       (ec_done),
        .ec_trade_qty  (ec_trade_qty),
        .ec_new_inc_rem(ec_new_inc_rem),
        .ec_trade_buy_id(ec_trade_buy_id),
        .ec_trade_sell_id(ec_trade_sell_id),
        .ec_trade_price(ec_trade_price),
        .ec_upd_idx    (ec_upd_idx),
        .ec_upd_qty    (ec_upd_qty),
        .trade_valid   (trade_valid),
        .trade_ready   (trade_ready),
        .trade_buy_id  (trade_buy_id),
        .trade_sell_id (trade_sell_id),
        .trade_price   (trade_price),
        .trade_qty     (trade_qty),
        .trade_latency (trade_latency),
        .order_accepted(order_accepted),
        .order_done    (order_done),
        .trade_accepted(trade_accepted),
        .err_valid     (err_valid),
        .err_code      (err_code),
        .err_id        (err_id),
        .busy          (busy)
    );

    // Instantiate exec_commit
    exec_commit u_exec_commit (
        .clk              (clk),
        .rst              (rst),
        .start            (ec_start),
        .inc_side         (u_matcher_seq.inc_side_r),
        .inc_id           (u_matcher_seq.inc_id_r),
        .inc_remaining    (u_matcher_seq.inc_remaining_r),
        .res_idx          (ob_rsp_idx),
        .res_id           (ob_rsp_id),
        .res_price        (ob_rsp_price),
        .res_qty          (ob_rsp_qty),
        .done             (ec_done),
        .trade_qty        (ec_trade_qty),
        .new_inc_remaining(ec_new_inc_rem),
        .new_res_qty      (),
        .trade_buy_id     (ec_trade_buy_id),
        .trade_sell_id    (ec_trade_sell_id),
        .trade_price      (ec_trade_price),
        .upd_idx          (ec_upd_idx),
        .upd_qty          (ec_upd_qty)
    );

endmodule
