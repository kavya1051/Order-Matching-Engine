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

      // Pending-packet flags
    reg              stats_pending;

    // 1-entry error buffer
    // Drops new error if buffer occupied (documented in header).
    reg              err_buf_valid;
    reg [3:0]        err_buf_code;
    reg [`ID_W-1:0]  err_buf_id;

    // Latched TRADE fields (captured when trade_valid && trade_ready)
    reg [`ID_W-1:0]  lt_buy_id;
    reg [`ID_W-1:0]  lt_sell_id;
    reg [`PRICE_W-1:0] lt_price;
    reg [`QTY_W-1:0] lt_qty;
    reg [15:0]       lt_latency;

    // Latched STATS fields (captured at stats_req)
    reg [31:0]       ls_orders;
    reg [31:0]       ls_trades;
    reg [31:0]       ls_active;

    // Serialisation FSM
    // State encodes which byte we are about to send.
    // Packet type is tracked via pkt_type_r.
    localparam PKT_NONE  = 2'd0;
    localparam PKT_TRADE = 2'd1;
    localparam PKT_ERR   = 2'd2;
    localparam PKT_STATS = 2'd3;

    reg [1:0]  pkt_type_r;
    reg [3:0]  byte_idx;       // 0 = header, counting up to N-1
    reg [7:0]  chk_acc;        // running XOR accumulator (bytes 1..N-1)

endmodule