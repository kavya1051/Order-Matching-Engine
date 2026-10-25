// =============================================================================
// File        : trade_output.v
// Project     : FPGA Order Matching Engine — Pipelined Architecture
// Purpose     : Serialises TRADE, ERROR, STATS, and STATS_EXT packets onto uart_tx.
//               Priority: TRADE > ERROR > STATS -> STATS_EXT.
//               Includes an 8-entry error FIFO to prevent error drops during bursts.
//               Discards trade packets over UART while bench_running is active.
//
// Packet formats (all multi-byte fields big-endian):
//   TRADE (12 bytes):
//     B0    0x55 header
//     B1-2  buy_order_id
//     B3-4  sell_order_id
//     B5-6  trade_price
//     B7-8  trade_qty
//     B9-10 latency_cycles (saturated 16-bit)
//     B11   XOR checksum of bytes 1..10
//
//   STATS (14 bytes):
//     B0    0x66 header
//     B1-4  orders_processed (32-bit)
//     B5-8  trades_executed  (32-bit)
//     B9-12 active_cycles    (32-bit)
//     B13   XOR checksum of bytes 1..12
//
//   STATS_EXT (16 bytes, sent right after STATS):
//     B0    0x67 header
//     B1-2  min_latency      (16-bit)
//     B3-4  max_latency      (16-bit)
//     B5-8  sum_latency      (32-bit)
//     B9-10 fifo_hwm         (16-bit)
//     B11-12 overflow_count  (16-bit)
//     B13-14 dropped_errors  (16-bit)
//     B15   XOR checksum of bytes 1..14
//
//   ERROR (5 bytes):
//     B0    0xEE header
//     B1    error_code (lower 4 bits, zero-extended)
//     B2-3  order_id
//     B4    XOR checksum of bytes 1..3
// =============================================================================

`timescale 1ns / 1ps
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
    output wire              dropped_err_pulse,

    // Stats source
    input  wire              stats_req,
    input  wire [31:0]       snap_orders,
    input  wire [31:0]       snap_trades,
    input  wire [31:0]       snap_active,

    // Extended Stats source
    input  wire [15:0]       snap_min_latency,
    input  wire [15:0]       snap_max_latency,
    input  wire [31:0]       snap_sum_latency,
    input  wire [15:0]       snap_fifo_hwm,
    input  wire [15:0]       snap_overflow_cnt,
    input  wire [15:0]       snap_dropped_errors,

    // Benchmark control
    input  wire              bench_running,

    // UART TX
    output reg               tx_valid,
    output reg  [7:0]        tx_data,
    input  wire              tx_ready
);

     // Error FIFO (depth 8)
    wire [19:0] err_fifo_wr_data = {err_code, err_id};
    wire [19:0] err_fifo_rd_data;
    wire        err_fifo_full;
    wire        err_fifo_empty;
    reg         err_fifo_rd_en;

    assign dropped_err_pulse = err_valid && err_fifo_full;

    sync_fifo #(
        .WIDTH (20),
        .DEPTH (8),
        .ADDR_W(3)
    ) u_err_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (err_valid && !err_fifo_full),
        .wr_data (err_fifo_wr_data),
        .full    (err_fifo_full),
        .rd_en   (err_fifo_rd_en),
        .rd_data (err_fifo_rd_data),
        .empty   (err_fifo_empty),
        .count   (),
        .overflow()
    );

    wire [3:0]       current_err_code = err_fifo_rd_data[19:16];
    wire [`ID_W-1:0] current_err_id   = err_fifo_rd_data[15:0];

     // Latched packet fields
    reg        stats_pending;
    reg        stats_ext_pending;

    reg [`ID_W-1:0]    lt_buy_id;
    reg [`ID_W-1:0]    lt_sell_id;
    reg [`PRICE_W-1:0] lt_price;
    reg [`QTY_W-1:0]   lt_qty;
    reg [15:0]         lt_latency;

    reg [3:0]          lt_err_code;
    reg [`ID_W-1:0]    lt_err_id;

    reg [31:0]         ls_orders;
    reg [31:0]         ls_trades;
    reg [31:0]         ls_active;

    reg [15:0]         ls_min_lat;
    reg [15:0]         ls_max_lat;
    reg [31:0]         ls_sum_lat;
    reg [15:0]         ls_hwm;
    reg [15:0]         ls_ovf;
    reg [15:0]         ls_drop;

    // Serialisation packet types
    localparam PKT_NONE      = 3'd0;
    localparam PKT_TRADE     = 3'd1;
    localparam PKT_ERR       = 3'd2;
    localparam PKT_STATS     = 3'd3;
    localparam PKT_STATS_EXT = 3'd4;

    reg [2:0]  pkt_type_r;
    reg [4:0]  byte_idx;
    reg [7:0]  chk_acc;

    wire [4:0] last_byte =
        (pkt_type_r == PKT_TRADE)     ? 5'd11 :
        (pkt_type_r == PKT_ERR)       ? 5'd4  :
        (pkt_type_r == PKT_STATS)     ? 5'd13 :
        (pkt_type_r == PKT_STATS_EXT) ? 5'd15 : 5'd0;

     // Combinational next byte calculation based on (byte_idx + 1)
    wire [4:0] next_idx = byte_idx + 5'd1;
    reg  [7:0] next_byte;

     always @(*) begin
        next_byte = 8'd0;
        if (next_idx == last_byte) begin
            next_byte = chk_acc;
        end else begin
            case (pkt_type_r)
                PKT_TRADE: begin
                    case (next_idx)
                        5'd1:  next_byte = lt_buy_id[`ID_W-1:8];
                        5'd2:  next_byte = lt_buy_id[7:0];
                        5'd3:  next_byte = lt_sell_id[`ID_W-1:8];
                        5'd4:  next_byte = lt_sell_id[7:0];
                        5'd5:  next_byte = lt_price[`PRICE_W-1:8];
                        5'd6:  next_byte = lt_price[7:0];
                        5'd7:  next_byte = lt_qty[`QTY_W-1:8];
                        5'd8:  next_byte = lt_qty[7:0];
                        5'd9:  next_byte = lt_latency[15:8];
                        5'd10: next_byte = lt_latency[7:0];
                        default: next_byte = 8'd0;
                    endcase
                end

                PKT_ERR: begin
                    case (next_idx)
                        5'd1:  next_byte = {4'd0, lt_err_code};
                        5'd2:  next_byte = lt_err_id[`ID_W-1:8];
                        5'd3:  next_byte = lt_err_id[7:0];
                        default: next_byte = 8'd0;
                    endcase
                end

                PKT_STATS: begin
                    case (next_idx)
                        5'd1:  next_byte = ls_orders[31:24];
                        5'd2:  next_byte = ls_orders[23:16];
                        5'd3:  next_byte = ls_orders[15:8];
                        5'd4:  next_byte = ls_orders[7:0];
                        5'd5:  next_byte = ls_trades[31:24];
                        5'd6:  next_byte = ls_trades[23:16];
                        5'd7:  next_byte = ls_trades[15:8];
                        5'd8:  next_byte = ls_trades[7:0];
                        5'd9:  next_byte = ls_active[31:24];
                        5'd10: next_byte = ls_active[23:16];
                        5'd11: next_byte = ls_active[15:8];
                        5'd12: next_byte = ls_active[7:0];
                        default: next_byte = 8'd0;
                    endcase
                end

                PKT_STATS_EXT: begin
                    case (next_idx)
                        5'd1:  next_byte = ls_min_lat[15:8];
                        5'd2:  next_byte = ls_min_lat[7:0];
                        5'd3:  next_byte = ls_max_lat[15:8];
                        5'd4:  next_byte = ls_max_lat[7:0];
                        5'd5:  next_byte = ls_sum_lat[31:24];
                        5'd6:  next_byte = ls_sum_lat[23:16];
                        5'd7:  next_byte = ls_sum_lat[15:8];
                        5'd8:  next_byte = ls_sum_lat[7:0];
                        5'd9:  next_byte = ls_hwm[15:8];
                        5'd10: next_byte = ls_hwm[7:0];
                        5'd11: next_byte = ls_ovf[15:8];
                        5'd12: next_byte = ls_ovf[7:0];
                        5'd13: next_byte = ls_drop[15:8];
                        5'd14: next_byte = ls_drop[7:0];
                        default: next_byte = 8'd0;
                    endcase
                end

                default: next_byte = 8'd0;
            endcase
        end
    end

     always @(posedge clk) begin
        if (rst) begin
            trade_ready       <= 1'b1;
            tx_valid          <= 1'b0;
            tx_data           <= 8'd0;
            pkt_type_r        <= PKT_NONE;
            byte_idx          <= 5'd0;
            chk_acc           <= 8'd0;
            stats_pending     <= 1'b0;
            stats_ext_pending <= 1'b0;
            err_fifo_rd_en    <= 1'b0;
            lt_buy_id         <= {`ID_W{1'b0}};
            lt_sell_id        <= {`ID_W{1'b0}};
            lt_price          <= {`PRICE_W{1'b0}};
            lt_qty            <= {`QTY_W{1'b0}};
            lt_latency        <= 16'd0;
            lt_err_code       <= 4'd0;
            lt_err_id         <= {`ID_W{1'b0}};
            ls_orders         <= 32'd0;
            ls_trades         <= 32'd0;
            ls_active         <= 32'd0;
            ls_min_lat        <= 16'd0;
            ls_max_lat        <= 16'd0;
            ls_sum_lat        <= 32'd0;
            ls_hwm            <= 16'd0;
            ls_ovf            <= 16'd0;
            ls_drop           <= 16'd0;
        end else begin
            err_fifo_rd_en <= 1'b0;

            if (stats_req) begin
                stats_pending     <= 1'b1;
                stats_ext_pending <= 1'b1;
            end

            // Trade consumption: discard if benchmark running
            if (bench_running) begin
                trade_ready <= 1'b1;
            end

             // Main TX Serialisation FSM
            if (pkt_type_r == PKT_NONE) begin
                if (!bench_running && trade_valid) begin
                    // Priority 1: Trade
                    pkt_type_r  <= PKT_TRADE;
                    lt_buy_id   <= trade_buy_id;
                    lt_sell_id  <= trade_sell_id;
                    lt_price    <= trade_price;
                    lt_qty      <= trade_qty;
                    lt_latency  <= trade_latency;
                    trade_ready <= 1'b0;
                    byte_idx    <= 5'd0;
                    chk_acc     <= 8'd0;
                    tx_valid    <= 1'b1;
                    tx_data     <= `PKT_HEADER_TRADE;
                end else if (!err_fifo_empty) begin
                    // Priority 2: Error
                    pkt_type_r     <= PKT_ERR;
                    lt_err_code    <= current_err_code;
                    lt_err_id      <= current_err_id;
                    err_fifo_rd_en <= 1'b1;
                    trade_ready    <= 1'b0;
                    byte_idx       <= 5'd0;
                    chk_acc        <= 8'd0;
                    tx_valid       <= 1'b1;
                    tx_data        <= `PKT_HEADER_ERR;
                end else if (stats_pending) begin
                    // Priority 3: Stats (latches stable snap_* from perf_counters)
                    pkt_type_r    <= PKT_STATS;
                    stats_pending <= 1'b0;
                    ls_orders     <= snap_orders;
                    ls_trades     <= snap_trades;
                    ls_active     <= snap_active;
                    ls_min_lat    <= snap_min_latency;
                    ls_max_lat    <= snap_max_latency;
                    ls_sum_lat    <= snap_sum_latency;
                    ls_hwm        <= snap_fifo_hwm;
                    ls_ovf        <= snap_overflow_cnt;
                    ls_drop       <= snap_dropped_errors;
                    trade_ready   <= 1'b0;
                    byte_idx      <= 5'd0;
                    chk_acc       <= 8'd0;
                    tx_valid      <= 1'b1;
                    tx_data       <= `PKT_HEADER_STATS;
                end else if (stats_ext_pending) begin
                    // Priority 4: Extended Stats
                    pkt_type_r        <= PKT_STATS_EXT;
                    stats_ext_pending <= 1'b0;
                    trade_ready       <= 1'b0;
                    byte_idx          <= 5'd0;
                    chk_acc           <= 8'd0;
                    tx_valid          <= 1'b1;
                    tx_data           <= `PKT_HEADER_STATS_EXT;
                end else begin
                    trade_ready <= 1'b1;
                    tx_valid    <= 1'b0;
                end
        end else begin
                // In progress: advance bytes upon tx_ready
                if (tx_valid && tx_ready) begin
                    if (byte_idx == last_byte) begin
                        // Completed packet
                        tx_valid <= 1'b0;
                        if (pkt_type_r == PKT_STATS && stats_ext_pending) begin
                            // Immediately chain into STATS_EXT
                            pkt_type_r        <= PKT_STATS_EXT;
                            stats_ext_pending <= 1'b0;
                            byte_idx          <= 5'd0;
                            chk_acc           <= 8'd0;
                            tx_valid          <= 1'b1;
                            tx_data           <= `PKT_HEADER_STATS_EXT;
                        end else begin
                            pkt_type_r  <= PKT_NONE;
                            trade_ready <= 1'b1;
                        end
                    end else begin
                        byte_idx <= next_idx;
                        tx_valid <= 1'b1;
                        tx_data  <= next_byte;

                        // Checksum accumulation of bytes 1..last_byte-1
                        if (next_idx == 5'd1) begin
                            chk_acc <= next_byte;
                        end else if (next_idx < last_byte) begin
                            chk_acc <= chk_acc ^ next_byte;
                        end
                    end
                end
            end
        end

     end

endmodule