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

      // Byte selection: combinational MUX based on pkt_type_r and byte_idx
    reg [7:0] cur_byte;

    always @(*) begin
        cur_byte = 8'd0;
        case (pkt_type_r)
            PKT_TRADE: begin
                case (byte_idx)
                    4'd0:  cur_byte = `PKT_HEADER_TRADE;
                    4'd1:  cur_byte = lt_buy_id[`ID_W-1:8];
                    4'd2:  cur_byte = lt_buy_id[7:0];
                    4'd3:  cur_byte = lt_sell_id[`ID_W-1:8];
                    4'd4:  cur_byte = lt_sell_id[7:0];
                    4'd5:  cur_byte = lt_price[`PRICE_W-1:8];
                    4'd6:  cur_byte = lt_price[7:0];
                    4'd7:  cur_byte = lt_qty[`QTY_W-1:8];
                    4'd8:  cur_byte = lt_qty[7:0];
                    4'd9:  cur_byte = lt_latency[15:8];
                    4'd10: cur_byte = lt_latency[7:0];
                    4'd11: cur_byte = chk_acc;   // XOR of bytes 1..10 (sent after)
                    default: cur_byte = 8'd0;
                endcase
            end

            PKT_ERR: begin
                case (byte_idx)
                    4'd0:  cur_byte = `PKT_HEADER_ERR;
                    4'd1:  cur_byte = {4'd0, err_buf_code};
                    4'd2:  cur_byte = err_buf_id[`ID_W-1:8];
                    4'd3:  cur_byte = err_buf_id[7:0];
                    4'd4:  cur_byte = chk_acc;   // XOR of bytes 1..3
                    default: cur_byte = 8'd0;
                endcase
            end

            PKT_STATS: begin
                case (byte_idx)
                    4'd0:  cur_byte = `PKT_HEADER_STATS;
                    4'd1:  cur_byte = ls_orders[31:24];
                    4'd2:  cur_byte = ls_orders[23:16];
                    4'd3:  cur_byte = ls_orders[15:8];
                    4'd4:  cur_byte = ls_orders[7:0];
                    4'd5:  cur_byte = ls_trades[31:24];
                    4'd6:  cur_byte = ls_trades[23:16];
                    4'd7:  cur_byte = ls_trades[15:8];
                    4'd8:  cur_byte = ls_trades[7:0];
                    4'd9:  cur_byte = ls_active[31:24];
                    4'd10: cur_byte = ls_active[23:16];
                    4'd11: cur_byte = ls_active[15:8];
                    4'd12: cur_byte = ls_active[7:0];
                    4'd13: cur_byte = chk_acc;   // XOR of bytes 1..12
                    default: cur_byte = 8'd0;
                endcase
            end

            default: cur_byte = 8'd0;
        endcase
    end

      // Last byte index per packet type
    wire [3:0] last_byte =
        (pkt_type_r == PKT_TRADE) ? 4'd11 :
        (pkt_type_r == PKT_ERR)   ? 4'd4  :
        (pkt_type_r == PKT_STATS) ? 4'd13 : 4'd0;

         // Main sequential logic
    always @(posedge clk) begin
        if (rst) begin
            trade_ready   <= 1'b1;
            tx_valid      <= 1'b0;
            tx_data       <= 8'd0;
            pkt_type_r    <= PKT_NONE;
            byte_idx      <= 4'd0;
            chk_acc       <= 8'd0;
            stats_pending <= 1'b0;
            err_buf_valid <= 1'b0;
            err_buf_code  <= 4'd0;
            err_buf_id    <= {`ID_W{1'b0}};
            lt_buy_id     <= {`ID_W{1'b0}};
            lt_sell_id    <= {`ID_W{1'b0}};
            lt_price      <= {`PRICE_W{1'b0}};
            lt_qty        <= {`QTY_W{1'b0}};
            lt_latency    <= 16'd0;
            ls_orders     <= 32'd0;
            ls_trades     <= 32'd0;
            ls_active     <= 32'd0;
        end else begin

            // Accept incoming sources (always, regardless of TX state)

            // Error buffer: capture if empty; drop silently if occupied
            if (err_valid && !err_buf_valid) begin
                err_buf_valid <= 1'b1;
                err_buf_code  <= err_code;
                err_buf_id    <= err_id;
            end

            // Stats: mark pending (idempotent)
            if (stats_req) begin
                stats_pending <= 1'b1;
            end

            // Serialisation FSM
            if (pkt_type_r == PKT_NONE) begin
                // Idle: select next packet by priority
                tx_valid <= 1'b0;

                if (trade_valid && trade_ready) begin
                    // Capture TRADE fields and start immediately
                    lt_buy_id     <= trade_buy_id;
                    lt_sell_id    <= trade_sell_id;
                    lt_price      <= trade_price;
                    lt_qty        <= trade_qty;
                    lt_latency    <= trade_latency;
                    pkt_type_r    <= PKT_TRADE;
                    byte_idx      <= 4'd0;
                    chk_acc       <= 8'd0;
                    trade_ready   <= 1'b0;
                end else if (err_buf_valid) begin
                    pkt_type_r  <= PKT_ERR;
                    byte_idx    <= 4'd0;
                    chk_acc     <= 8'd0;
                    trade_ready <= 1'b0;
                end else if (stats_pending) begin
                    pkt_type_r    <= PKT_STATS;
                    byte_idx      <= 4'd0;
                    chk_acc       <= 8'd0;
                    stats_pending <= 1'b0;
                    trade_ready   <= 1'b0;
                    ls_orders     <= snap_orders;
                    ls_trades     <= snap_trades;
                    ls_active     <= snap_active;
                end

            end else begin
                // Actively serialising a packet
                if (!tx_valid) begin
                    // Load next byte into TX
                    tx_valid <= 1'b1;
                    tx_data  <= cur_byte;
                end else if (tx_ready) begin
                    // Current byte accepted by uart_tx
                    if (byte_idx == last_byte) begin
                        // Packet complete
                        tx_valid      <= 1'b0;
                        pkt_type_r    <= PKT_NONE;
                        trade_ready   <= 1'b1;
                        // Clear consumed sources
                        if (pkt_type_r == PKT_ERR) begin
                            err_buf_valid <= 1'b0;
                        end
                    end else begin
                        tx_valid <= 1'b0;   // de-assert briefly to reload next byte
                        byte_idx <= byte_idx + 4'd1;
                        // Accumulate checksum for byte being sent (bytes 1..last-1)
                        if (byte_idx >= 4'd1) begin
                            chk_acc <= chk_acc ^ cur_byte;
                        end
                    end
                end
            end
        end
    end

endmodule