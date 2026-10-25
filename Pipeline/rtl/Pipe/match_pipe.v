`timescale 1ns / 1ps
`include "me_defs.vh"

module match_pipe #(
    parameter ID_W          = 16,
    parameter PRICE_W       = 16,
    parameter QTY_W         = 16,
    parameter TS_W          = 16,
    parameter CYC_W         = 32,
    parameter FIFO_RECORD_W = 97,
    parameter FORWARDING    = 1
) (
    input  wire                      clk,
    input  wire                      rst,
    input  wire [CYC_W-1:0]          cycle_cnt,

    // Input FIFO interface
    input  wire                      fifo_empty,
    output reg                       fifo_rd_en,
    input  wire [FIFO_RECORD_W-1:0]  fifo_rd_data,

    // BUY Book interface
    input  wire                      buy_head_valid,
    input  wire [ID_W-1:0]           buy_head_id,
    input  wire [PRICE_W-1:0]        buy_head_price,
    input  wire [QTY_W-1:0]          buy_head_qty,
    input  wire                      buy_next_valid,
    input  wire [ID_W-1:0]           buy_next_id,
    input  wire [PRICE_W-1:0]        buy_next_price,
    input  wire [QTY_W-1:0]          buy_next_qty,
    input  wire                      buy_empty,
    input  wire                      buy_full,
    input  wire                      buy_ins_rejected,
    output reg                       buy_ins_valid,
    output reg  [ID_W-1:0]           buy_ins_id,
    output reg  [PRICE_W-1:0]        buy_ins_price,
    output reg  [QTY_W-1:0]          buy_ins_qty,
    output reg                       buy_pop_valid,
    output reg                       buy_upd_valid,
    output reg  [QTY_W-1:0]          buy_upd_qty,

    // SELL Book interface
    input  wire                      sell_head_valid,
    input  wire [ID_W-1:0]           sell_head_id,
    input  wire [PRICE_W-1:0]        sell_head_price,
    input  wire [QTY_W-1:0]          sell_head_qty,
    input  wire                      sell_next_valid,
    input  wire [ID_W-1:0]           sell_next_id,
    input  wire [PRICE_W-1:0]        sell_next_price,
    input  wire [QTY_W-1:0]          sell_next_qty,
    input  wire                      sell_empty,
    input  wire                      sell_full,
    input  wire                      sell_ins_rejected,
    output reg                       sell_ins_valid,
    output reg  [ID_W-1:0]           sell_ins_id,
    output reg  [PRICE_W-1:0]        sell_ins_price,
    output reg  [QTY_W-1:0]          sell_ins_qty,
    output reg                       sell_pop_valid,
    output reg                       sell_upd_valid,
    output reg  [QTY_W-1:0]          sell_upd_qty,

    // Trade output interface
    input  wire                      trade_ready,
    output reg                       trade_valid,
    output reg  [ID_W-1:0]           trade_buy_id,
    output reg  [ID_W-1:0]           trade_sell_id,
    output reg  [PRICE_W-1:0]        trade_price,
    output reg  [QTY_W-1:0]          trade_qty,
    output reg  [15:0]               trade_latency,

    // Status and event pulses
    output reg                       order_accepted,
    output reg                       order_done,
    output reg                       trade_accepted,
    output reg                       err_valid,
    output reg  [3:0]                err_code,
    output reg  [ID_W-1:0]           err_id,
    output wire                      busy
);


    // Control & Stall signals
    
    wire stall_p3;
    wire stall_p2;
    reg  stall_p1;
    reg  stall_p0;

    // P3 stalls only if trade output is not ready when a trade is valid
    assign stall_p3 = trade_valid && !trade_ready;
    assign stall_p2 = stall_p3;

    // Multi-match loop flag
    reg looping_r;

endmodule