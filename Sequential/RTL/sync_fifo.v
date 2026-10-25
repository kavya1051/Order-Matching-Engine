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

       // Sequential logic
    always @(posedge clk) begin
        if (rst) begin
            wr_ptr  <= {ADDR_W{1'b0}};
            rd_ptr  <= {ADDR_W{1'b0}};
            count_r <= {(ADDR_W+1){1'b0}};
            overflow<= 1'b0;
        end else begin
            overflow <= 1'b0;   // default: no overflow pulse

            // Write
            if (wr_en && full && !do_rd) begin
                overflow <= 1'b1;   // write ignored; raise overflow
            end else if (do_wr) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= (wr_ptr == DEPTH[ADDR_W-1:0] - {{(ADDR_W-1){1'b0}},1'b1})
                               ? {ADDR_W{1'b0}} : wr_ptr + {{(ADDR_W-1){1'b0}},1'b1};
            end

            // Read
            if (do_rd) begin
                rd_ptr <= (rd_ptr == DEPTH[ADDR_W-1:0] - {{(ADDR_W-1){1'b0}},1'b1})
                          ? {ADDR_W{1'b0}} : rd_ptr + {{(ADDR_W-1){1'b0}},1'b1};
            end

            // Count update
            if (do_wr && !do_rd) begin
                count_r <= count_r + {{ADDR_W{1'b0}},1'b1};
            end else if (do_rd && !do_wr) begin
                count_r <= count_r - {{ADDR_W{1'b0}},1'b1};
            end
            // do_wr && do_rd: count unchanged
        end
    end


endmodule
