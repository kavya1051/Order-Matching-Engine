`include "me_defs.vh"

module order_book (
    input  wire                  clk,
    input  wire                  rst,

    // Command port
    input  wire                  cmd_valid,
    output reg                   cmd_ready,
    input  wire [1:0]            cmd_op,
    input  wire                  cmd_side,
    input  wire [`BIDX_W-1:0]    cmd_idx,
    input  wire [`ID_W-1:0]      cmd_id,
    input  wire [`PRICE_W-1:0]   cmd_price,
    input  wire [`QTY_W-1:0]     cmd_qty,

    // Response port
    output reg                   rsp_valid,
    output reg                   rsp_found,
    output reg                   rsp_full,
    output reg  [`BIDX_W-1:0]    rsp_idx,
    output reg  [`ID_W-1:0]      rsp_id,
    output reg  [`PRICE_W-1:0]   rsp_price,
    output reg  [`QTY_W-1:0]     rsp_qty,

    // Status (combinational)
    output wire [`BIDX_W:0]      buy_count,
    output wire [`BIDX_W:0]      sell_count,
    output wire                  buy_empty,
    output wire                  sell_empty,
    output wire                  buy_full,
    output wire                  sell_full
);

// BUY side storage

    reg                  buy_valid [`BOOK_DEPTH-1:0];
    reg [`ID_W-1:0]      buy_id    [`BOOK_DEPTH-1:0];
    reg [`PRICE_W-1:0]   buy_price [`BOOK_DEPTH-1:0];
    reg [`QTY_W-1:0]     buy_qty   [`BOOK_DEPTH-1:0];
    reg [31:0]           buy_seq   [`BOOK_DEPTH-1:0];

// SELL side storage

    reg                  sell_valid [`BOOK_DEPTH-1:0];
    reg [`ID_W-1:0]      sell_id    [`BOOK_DEPTH-1:0];
    reg [`PRICE_W-1:0]   sell_price [`BOOK_DEPTH-1:0];
    reg [`QTY_W-1:0]     sell_qty   [`BOOK_DEPTH-1:0];
    reg [31:0]           sell_seq   [`BOOK_DEPTH-1:0];

// Sequence counter (incremented on every successful INSERT)

    reg [31:0] seq_counter;

// Order counts

    reg [`BIDX_W:0] buy_count_r;
    reg [`BIDX_W:0] sell_count_r;

    assign buy_count  = buy_count_r;
    assign sell_count = sell_count_r;
    assign buy_empty  = (buy_count_r  == {(`BIDX_W+1){1'b0}});
    assign sell_empty = (sell_count_r == {(`BIDX_W+1){1'b0}});
    assign buy_full   = (buy_count_r  == `BOOK_DEPTH);
    assign sell_full  = (sell_count_r == `BOOK_DEPTH);


endmodule