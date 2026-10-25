`timescale 1ns / 1ps
`include "me_defs.vh"

module engine_pipe #(
    parameter ID_W             = `ID_W,
    parameter PRICE_W          = `PRICE_W,
    parameter QTY_W            = `QTY_W,
    parameter TS_W             = `TS_W,
    parameter CYC_W            = `CYC_W,
    parameter BOOK_DEPTH       = `BOOK_DEPTH,
    parameter BIDX_W           = `BIDX_W,
    parameter FIFO_RECORD_W    = `FIFO_RECORD_W,
    parameter TRADE_FIFO_DEPTH = 64,
    parameter FORWARDING       = 1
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

    // Trade output to UART trade output module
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

    // Pack order into FIFO record
    wire [FIFO_RECORD_W-1:0] fifo_rd_data = {ord_arrival_cycle, ord_ts, ord_qty,
                                             ord_price, ord_id, ord_side};
    wire fifo_empty = !ord_valid;
    wire fifo_rd_en;
    assign ord_ready = fifo_rd_en;

    // BUY Book wires
    wire                 buy_head_valid;
    wire [ID_W-1:0]      buy_head_id;
    wire [PRICE_W-1:0]   buy_head_price;
    wire [QTY_W-1:0]     buy_head_qty;
    wire                 buy_next_valid;
    wire [ID_W-1:0]      buy_next_id;
    wire [PRICE_W-1:0]   buy_next_price;
    wire [QTY_W-1:0]     buy_next_qty;
    wire                 buy_ins_rejected;
    wire                 buy_ins_valid;
    wire [ID_W-1:0]      buy_ins_id;
    wire [PRICE_W-1:0]   buy_ins_price;
    wire [QTY_W-1:0]     buy_ins_qty;
    wire                 buy_pop_valid;
    wire                 buy_upd_valid;
    wire [QTY_W-1:0]     buy_upd_qty;

    // SELL Book wires
    wire                 sell_head_valid;
    wire [ID_W-1:0]      sell_head_id;
    wire [PRICE_W-1:0]   sell_head_price;
    wire [QTY_W-1:0]     sell_head_qty;
    wire                 sell_next_valid;
    wire [ID_W-1:0]      sell_next_id;
    wire [PRICE_W-1:0]   sell_next_price;
    wire [QTY_W-1:0]     sell_next_qty;
    wire                 sell_ins_rejected;
    wire                 sell_ins_valid;
    wire [ID_W-1:0]      sell_ins_id;
    wire [PRICE_W-1:0]   sell_ins_price;
    wire [QTY_W-1:0]     sell_ins_qty;
    wire                 sell_pop_valid;
    wire                 sell_upd_valid;
    wire [QTY_W-1:0]     sell_upd_qty;

    // Instantiate BUY Book
    book_side_sorted #(
        .DEPTH   (BOOK_DEPTH),
        .SIDE    (0), // BUY
        .ID_W    (ID_W),
        .PRICE_W (PRICE_W),
        .QTY_W   (QTY_W),
        .COUNT_W (BIDX_W + 1)
    ) u_buy_book (
        .clk             (clk),
        .rst             (rst),
        .ins_valid       (buy_ins_valid),
        .ins_id          (buy_ins_id),
        .ins_price       (buy_ins_price),
        .ins_qty         (buy_ins_qty),
        .pop_valid       (buy_pop_valid),
        .upd_valid       (buy_upd_valid),
        .upd_qty         (buy_upd_qty),
        .head_valid      (buy_head_valid),
        .head_id         (buy_head_id),
        .head_price      (buy_head_price),
        .head_qty        (buy_head_qty),
        .next_head_valid (buy_next_valid),
        .next_head_id    (buy_next_id),
        .next_head_price (buy_next_price),
        .next_head_qty   (buy_next_qty),
        .count           (buy_count),
        .empty           (buy_empty),
        .full            (buy_full),
        .ins_rejected    (buy_ins_rejected)
    );

    // Instantiate SELL Book
    book_side_sorted #(
        .DEPTH   (BOOK_DEPTH),
        .SIDE    (1), // SELL
        .ID_W    (ID_W),
        .PRICE_W (PRICE_W),
        .QTY_W   (QTY_W),
        .COUNT_W (BIDX_W + 1)
    ) u_sell_book (
        .clk             (clk),
        .rst             (rst),
        .ins_valid       (sell_ins_valid),
        .ins_id          (sell_ins_id),
        .ins_price       (sell_ins_price),
        .ins_qty         (sell_ins_qty),
        .pop_valid       (sell_pop_valid),
        .upd_valid       (sell_upd_valid),
        .upd_qty         (sell_upd_qty),
        .head_valid      (sell_head_valid),
        .head_id         (sell_head_id),
        .head_price      (sell_head_price),
        .head_qty        (sell_head_qty),
        .next_head_valid (sell_next_valid),
        .next_head_id    (sell_next_id),
        .next_head_price (sell_next_price),
        .next_head_qty   (sell_next_qty),
        .count           (sell_count),
        .empty           (sell_empty),
        .full            (sell_full),
        .ins_rejected    (sell_ins_rejected)
    );

    // Trade FIFO wires
    localparam TRADE_REC_W = 16 + QTY_W + PRICE_W + ID_W + ID_W;
    wire                     raw_trade_valid;
    wire                     raw_trade_ready;
    wire [ID_W-1:0]          raw_trade_buy_id;
    wire [ID_W-1:0]          raw_trade_sell_id;
    wire [PRICE_W-1:0]       raw_trade_price;
    wire [QTY_W-1:0]         raw_trade_qty;
    wire [15:0]              raw_trade_latency;

    wire [TRADE_REC_W-1:0]   trade_fifo_wr_data = {raw_trade_latency, raw_trade_qty,
                                                   raw_trade_price, raw_trade_sell_id, raw_trade_buy_id};
    wire [TRADE_REC_W-1:0]   trade_fifo_rd_data;
    wire                     trade_fifo_full;
    wire                     trade_fifo_empty;

    assign raw_trade_ready = !trade_fifo_full;
    assign trade_valid     = !trade_fifo_empty;

    // Unpack trade from FIFO
    assign {trade_latency, trade_qty, trade_price,
            trade_sell_id, trade_buy_id} = trade_fifo_rd_data;

    // Instantiate Trade FIFO (FWFT sync_fifo)
    sync_fifo #(
        .WIDTH (TRADE_REC_W),
        .DEPTH (TRADE_FIFO_DEPTH),
        .ADDR_W(6)
    ) u_trade_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (raw_trade_valid && !trade_fifo_full),
        .wr_data (trade_fifo_wr_data),
        .full    (trade_fifo_full),
        .rd_en   (trade_valid && trade_ready),
        .rd_data (trade_fifo_rd_data),
        .empty   (trade_fifo_empty),
        .count   (),
        .overflow()
    );

    // Instantiate match_pipe
    match_pipe #(
        .ID_W         (ID_W),
        .PRICE_W      (PRICE_W),
        .QTY_W        (QTY_W),
        .TS_W         (TS_W),
        .CYC_W        (CYC_W),
        .FIFO_RECORD_W(FIFO_RECORD_W),
        .FORWARDING   (FORWARDING)
    ) u_match_pipe (
        .clk             (clk),
        .rst             (rst),
        .cycle_cnt       (cycle_cnt),
        .fifo_empty      (fifo_empty),
        .fifo_rd_en      (fifo_rd_en),
        .fifo_rd_data    (fifo_rd_data),
        .buy_head_valid  (buy_head_valid),
        .buy_head_id     (buy_head_id),
        .buy_head_price  (buy_head_price),
        .buy_head_qty    (buy_head_qty),
        .buy_next_valid  (buy_next_valid),
        .buy_next_id     (buy_next_id),
        .buy_next_price  (buy_next_price),
        .buy_next_qty    (buy_next_qty),
        .buy_empty       (buy_empty),
        .buy_full        (buy_full),
        .buy_ins_rejected(buy_ins_rejected),
        .buy_ins_valid   (buy_ins_valid),
        .buy_ins_id      (buy_ins_id),
        .buy_ins_price   (buy_ins_price),
        .buy_ins_qty     (buy_ins_qty),
        .buy_pop_valid   (buy_pop_valid),
        .buy_upd_valid   (buy_upd_valid),
        .buy_upd_qty     (buy_upd_qty),
        .sell_head_valid (sell_head_valid),
        .sell_head_id    (sell_head_id),
        .sell_head_price (sell_head_price),
        .sell_head_qty   (sell_head_qty),
        .sell_next_valid (sell_next_valid),
        .sell_next_id    (sell_next_id),
        .sell_next_price (sell_next_price),
        .sell_next_qty   (sell_next_qty),
        .sell_empty      (sell_empty),
        .sell_full       (sell_full),
        .sell_ins_rejected(sell_ins_rejected),
        .sell_ins_valid  (sell_ins_valid),
        .sell_ins_id     (sell_ins_id),
        .sell_ins_price  (sell_ins_price),
        .sell_ins_qty    (sell_ins_qty),
        .sell_pop_valid  (sell_pop_valid),
        .sell_upd_valid  (sell_upd_valid),
        .sell_upd_qty    (sell_upd_qty),
        .trade_ready     (raw_trade_ready),
        .trade_valid     (raw_trade_valid),
        .trade_buy_id    (raw_trade_buy_id),
        .trade_sell_id   (raw_trade_sell_id),
        .trade_price     (raw_trade_price),
        .trade_qty       (raw_trade_qty),
        .trade_latency   (raw_trade_latency),
        .order_accepted  (order_accepted),
        .order_done      (order_done),
        .trade_accepted  (trade_accepted),
        .err_valid       (err_valid),
        .err_code        (err_code),
        .err_id          (err_id),
        .busy            (busy)
    );

endmodule
