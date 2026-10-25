`ifndef ME_DEFS_VH
`define ME_DEFS_VH

// Clock and UART

`ifndef CLK_FREQ_HZ
  `define CLK_FREQ_HZ  100_000_000
`endif

`ifndef BAUD_RATE
  `define BAUD_RATE    115_200
`endif

// Data widths

`ifndef ID_W
  `define ID_W    16
`endif

`ifndef PRICE_W
  `define PRICE_W 16
`endif

`ifndef QTY_W
  `define QTY_W   16
`endif

`ifndef TS_W
  `define TS_W    16
`endif

`ifndef CYC_W
  `define CYC_W   32
`endif

`ifndef BOOK_DEPTH
  `define BOOK_DEPTH 16
`endif

`ifndef FIFO_DEPTH
  `define FIFO_DEPTH 16
`endif

// Book-index width.
// MUST be >= ceil(log2(BOOK_DEPTH)). Default 4 is correct for BOOK_DEPTH=16.
`ifndef BIDX_W
  `define BIDX_W 4
`endif

// FIFO record layout (packed, MSB first)
//
// Bit layout (at default widths, total = 97 bits):
//   [96:65]  arrival_cycle  (CYC_W  = 32 bits)
//   [64:49]  order_ts       (TS_W   = 16 bits)
//   [48:33]  order_qty      (QTY_W  = 16 bits)
//   [32:17]  order_price    (PRICE_W = 16 bits)
//   [16:1]   order_id       (ID_W   = 16 bits)
//   [0]      order_side     (1 bit)
//
// Pack:  {arrival_cycle, order_ts, order_qty, order_price, order_id, order_side}

`define FIFO_RECORD_W  (`CYC_W + `TS_W + `QTY_W + `PRICE_W + `ID_W + 1)

// Field bit positions (inclusive, LSB-first numbering)
`define FR_SIDE_BIT  0
`define FR_ID_LO     1
`define FR_ID_HI     (`ID_W)
`define FR_PRICE_LO  (`ID_W + 1)
`define FR_PRICE_HI  (`ID_W + `PRICE_W)
`define FR_QTY_LO    (`ID_W + `PRICE_W + 1)
`define FR_QTY_HI    (`ID_W + `PRICE_W + `QTY_W)
`define FR_TS_LO     (`ID_W + `PRICE_W + `QTY_W + 1)
`define FR_TS_HI     (`ID_W + `PRICE_W + `QTY_W + `TS_W)
`define FR_ARR_LO    (`ID_W + `PRICE_W + `QTY_W + `TS_W + 1)
`define FR_ARR_HI    (`ID_W + `PRICE_W + `QTY_W + `TS_W + `CYC_W)


// UART packet header bytes

`define PKT_HEADER_RX        8'hAA   // host -> FPGA frame marker
`define PKT_HEADER_TRADE     8'h55   // FPGA -> host trade packet
`define PKT_HEADER_STATS     8'h66   // FPGA -> host stats packet
`define PKT_HEADER_STATS_EXT 8'h67   // FPGA -> host extended stats packet
`define PKT_HEADER_ERR       8'hEE   // FPGA -> host error packet
 
// Packet type codes (host -> FPGA, byte 1)
`define PKT_TYPE_BUY         8'h01
`define PKT_TYPE_SELL        8'h02
`define PKT_TYPE_STATS_REQ   8'h03
`define PKT_TYPE_BENCH_START 8'h04

// Error codes
`define ERR_BAD_CHECKSUM   4'd1   // XOR mismatch
`define ERR_INVALID_TYPE   4'd2   // type byte not 01 / 02 / 03
`define ERR_ZERO_PQ        4'd3   // zero price or zero quantity
`define ERR_TIMEOUT        4'd4   // inter-byte timeout; parser resynced
`define ERR_FIFO_OVERFLOW  4'd5   // input FIFO overflow; order dropped
`define ERR_BOOK_FULL      4'd6   // order book full; remainder dropped

// Order-book opcodes
`define OP_INSERT    2'd0
`define OP_FIND_BEST 2'd1
`define OP_UPDATE    2'd2

// Side encoding
`define SIDE_BUY  1'b0
`define SIDE_SELL 1'b1

`endif // ME_DEFS_VH