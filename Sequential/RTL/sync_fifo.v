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

    // Storage
    reg [WIDTH-1:0]  mem [0:DEPTH-1];

    // Pointers and count
    reg [ADDR_W-1:0] wr_ptr;
    reg [ADDR_W-1:0] rd_ptr;
    reg [ADDR_W:0]   count_r;   // 0 .. DEPTH inclusive

    // Status flags
    assign full    = (count_r == DEPTH[ADDR_W:0]);
    assign empty   = (count_r == {(ADDR_W+1){1'b0}});
    assign count   = count_r;

    // FWFT: read data is always the head of the FIFO
    assign rd_data = mem[rd_ptr];

    // Internal control
    wire do_rd = rd_en && !empty;
    wire do_wr = wr_en && (!full || do_rd);

endmodule
