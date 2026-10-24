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

endmodule