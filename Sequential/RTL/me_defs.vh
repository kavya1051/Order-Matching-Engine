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
9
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
// MUST be >= ceil(log2(BOOK_DEPTH)).  Default 4 is correct for BOOK_DEPTH in [9,16].

`ifndef BIDX_W
  `define BIDX_W 4
`endif