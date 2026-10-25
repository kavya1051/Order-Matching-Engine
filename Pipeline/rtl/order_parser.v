`include "me_defs.vh"

module order_parser (
    input  wire              clk,
    input  wire              rst,

    // Byte stream from uart_rx
    input  wire              byte_valid,
    input  wire [7:0]        byte_data,

    // Cycle counter for arrival stamping (from perf_counters)
    input  wire [`CYC_W-1:0] arrival_cycle,

    // Parsed order outputs (1-cycle pulse on order_valid)
    output reg               order_valid,
    output reg               order_side,
    output reg  [`ID_W-1:0]  order_id,
    output reg  [`PRICE_W-1:0] order_price,
    output reg  [`QTY_W-1:0]  order_qty,
    output reg  [`TS_W-1:0]   order_ts,
    output reg  [`CYC_W-1:0]  order_arrival,

    // Stats request (1-cycle pulse)
    output reg               stats_req,

    // Error outputs (1-cycle pulse on err_valid)
    output reg               err_valid,
    output reg  [3:0]        err_code,
    output reg  [`ID_W-1:0]  err_id
);

// Derived constants
// Timeout: ~1 ms in clock cycles
    localparam TIMEOUT_CYCLES = `CLK_FREQ_HZ / 1000;   // 100 000 @ 100 MHz

// FSM state encoding
// HUNT      : wait for 0xAA header byte
// COLLECT   : accumulate bytes 1..10  (state value = byte index being waited for)
// VALIDATE  : check fields; emit pulse

    localparam S_HUNT     = 4'd0;
    localparam S_COLLECT1 = 4'd1;   // waiting for byte 1  (type)
    localparam S_COLLECT2 = 4'd2;   // waiting for byte 2  (id[15:8])
    localparam S_COLLECT3 = 4'd3;
    localparam S_COLLECT4 = 4'd4;
    localparam S_COLLECT5 = 4'd5;
    localparam S_COLLECT6 = 4'd6;
    localparam S_COLLECT7 = 4'd7;
    localparam S_COLLECT8 = 4'd8;
    localparam S_COLLECT9 = 4'd9;
    localparam S_COLLECT10= 4'd10;  // waiting for byte 10 (checksum)
    localparam S_VALIDATE = 4'd11;

    reg [3:0] state;

    // Packet assembly registers

    reg [7:0]  pkt_type;
    reg [7:0]  pkt_id_hi, pkt_id_lo;
    reg [7:0]  pkt_price_hi, pkt_price_lo;
    reg [7:0]  pkt_qty_hi,   pkt_qty_lo;
    reg [7:0]  pkt_ts_hi,    pkt_ts_lo;
    reg [7:0]  pkt_chksum;
    reg [7:0]  chk_acc;        // running XOR of bytes 1..9
    reg [`CYC_W-1:0] arr_latch; // latched arrival_cycle at first header

    // Inter-byte timeout counter

    // 20 bits: supports TIMEOUT_CYCLES up to 2^20 = 1 048 576
    // At 100 MHz this covers timeouts up to ~10 ms.
    reg [19:0] timeout_cnt;
    wire       timeout_tick = (timeout_cnt == TIMEOUT_CYCLES[19:0] - 20'd1);

    // Main FSM
    
    always @(posedge clk) begin
        if (rst) begin
            state       <= S_HUNT;
            timeout_cnt <= 20'd0;
            chk_acc     <= 8'd0;
            arr_latch   <= {`CYC_W{1'b0}};
            pkt_type    <= 8'd0;
            pkt_id_hi   <= 8'd0; pkt_id_lo   <= 8'd0;
            pkt_price_hi<= 8'd0; pkt_price_lo<= 8'd0;
            pkt_qty_hi  <= 8'd0; pkt_qty_lo  <= 8'd0;
            pkt_ts_hi   <= 8'd0; pkt_ts_lo   <= 8'd0;
            pkt_chksum  <= 8'd0;
            order_valid <= 1'b0;
            order_side  <= 1'b0;
            order_id    <= {`ID_W{1'b0}};
            order_price <= {`PRICE_W{1'b0}};
            order_qty   <= {`QTY_W{1'b0}};
            order_ts    <= {`TS_W{1'b0}};
            order_arrival<= {`CYC_W{1'b0}};
            stats_req   <= 1'b0;
            err_valid   <= 1'b0;
            err_code    <= 4'd0;
            err_id      <= {`ID_W{1'b0}};
        end else begin
            // Default: deassert 1-cycle pulses
            order_valid <= 1'b0;
            stats_req   <= 1'b0;
            err_valid   <= 1'b0;
            err_code    <= 4'd0;
            err_id      <= {`ID_W{1'b0}};

            case (state)

                // HUNT: scan for 0xAA header
                S_HUNT: begin
                    if (byte_valid && byte_data == `PKT_HEADER_RX) begin
                        arr_latch   <= arrival_cycle;
                        state       <= S_COLLECT1;
                        timeout_cnt <= 20'd0;
                        chk_acc     <= 8'd0;
                    end
                end

                // COLLECT bytes 1..10
                // Each state waits for one byte; timeout resyncs on expiry.
                S_COLLECT1: begin
                    if (byte_valid) begin
                        pkt_type    <= byte_data;
                        chk_acc     <= byte_data;      // XOR seed
                        state       <= S_COLLECT2;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {`ID_W{1'b0}};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT2: begin
                    if (byte_valid) begin
                        pkt_id_hi   <= byte_data;
                        chk_acc     <= chk_acc ^ byte_data;
                        state       <= S_COLLECT3;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {`ID_W{1'b0}};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT3: begin
                    if (byte_valid) begin
                        pkt_id_lo   <= byte_data;
                        chk_acc     <= chk_acc ^ byte_data;
                        state       <= S_COLLECT4;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {`ID_W{1'b0}};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT4: begin
                    if (byte_valid) begin
                        pkt_price_hi <= byte_data;
                        chk_acc      <= chk_acc ^ byte_data;
                        state        <= S_COLLECT5;
                        timeout_cnt  <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT5: begin
                    if (byte_valid) begin
                        pkt_price_lo <= byte_data;
                        chk_acc      <= chk_acc ^ byte_data;
                        state        <= S_COLLECT6;
                        timeout_cnt  <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT6: begin
                    if (byte_valid) begin
                        pkt_qty_hi  <= byte_data;
                        chk_acc     <= chk_acc ^ byte_data;
                        state       <= S_COLLECT7;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT7: begin
                    if (byte_valid) begin
                        pkt_qty_lo  <= byte_data;
                        chk_acc     <= chk_acc ^ byte_data;
                        state       <= S_COLLECT8;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT8: begin
                    if (byte_valid) begin
                        pkt_ts_hi   <= byte_data;
                        chk_acc     <= chk_acc ^ byte_data;
                        state       <= S_COLLECT9;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT9: begin
                    if (byte_valid) begin
                        pkt_ts_lo   <= byte_data;
                        chk_acc     <= chk_acc ^ byte_data;
                        state       <= S_COLLECT10;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                S_COLLECT10: begin
                    if (byte_valid) begin
                        pkt_chksum  <= byte_data;
                        state       <= S_VALIDATE;
                        timeout_cnt <= 20'd0;
                    end else if (timeout_tick) begin
                        state     <= S_HUNT;
                        err_valid <= 1'b1;
                        err_code  <= `ERR_TIMEOUT;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else begin
                        timeout_cnt <= timeout_cnt + 20'd1;
                    end
                end

                // VALIDATE: one cycle to check all fields and emit
                S_VALIDATE: begin
                    state <= S_HUNT;    // always return to hunt

                    if (chk_acc != pkt_chksum) begin
                        // Bad checksum — highest priority error
                        err_valid <= 1'b1;
                        err_code  <= `ERR_BAD_CHECKSUM;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else if ((pkt_type != `PKT_TYPE_BUY)  &&
                                 (pkt_type != `PKT_TYPE_SELL) &&
                                 (pkt_type != `PKT_TYPE_STATS_REQ)) begin
                        err_valid <= 1'b1;
                        err_code  <= `ERR_INVALID_TYPE;
                        err_id    <= {pkt_id_hi, pkt_id_lo};
                    end else if (pkt_type == `PKT_TYPE_STATS_REQ) begin
                        // Stats request — checksum already passed above
                        stats_req <= 1'b1;
                    end else begin
                        // BUY or SELL — check non-zero price & qty
                        if (({pkt_price_hi, pkt_price_lo} == 16'd0) ||
                            ({pkt_qty_hi,   pkt_qty_lo  } == 16'd0)) begin
                            err_valid <= 1'b1;
                            err_code  <= `ERR_ZERO_PQ;
                            err_id    <= {pkt_id_hi, pkt_id_lo};
                        end else begin
                            // Valid BUY/SELL order
                            order_valid   <= 1'b1;
                            order_side    <= (pkt_type == `PKT_TYPE_SELL) ? `SIDE_SELL : `SIDE_BUY;
                            order_id      <= {pkt_id_hi, pkt_id_lo};
                            order_price   <= {pkt_price_hi, pkt_price_lo};
                            order_qty     <= {pkt_qty_hi, pkt_qty_lo};
                            order_ts      <= {pkt_ts_hi, pkt_ts_lo};
                            order_arrival <= arr_latch;
                        end
                    end
                end

                default: state <= S_HUNT;
            endcase
        end
    end

endmodule