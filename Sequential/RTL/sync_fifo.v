module sync_fifo #(
    parameter WIDTH  = 8,
    parameter DEPTH  = 16,
    parameter ADDR_W = 4    // ceil(log2(DEPTH)); must match DEPTH
) (
    input  wire              clk,
    input  wire              rst,
    // Write port
    input  wire              wr_en,
    input  wire [WIDTH-1:0]  wr_data,
    output wire              full,
    // Read port (first-word-fall-through)
    input  wire              rd_en,
    output wire [WIDTH-1:0]  rd_data,
    output wire              empty,
    // Status
    output wire [ADDR_W:0]   count,
    output reg               overflow
);

endmodule
