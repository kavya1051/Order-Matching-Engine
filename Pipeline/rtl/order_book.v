`include "me_defs.vh"

module order_book (
    input  wire                  clk,
    input  wire                  rst,

    // Command port
    input  wire                  cmd_valid,
    output reg                   cmd_ready,
    input  wire [1:0]            cmd_op,
    input  wire                  cmd_side,
    input  wire [`BIDX_W-1:0]    cmd_idx,
    input  wire [`ID_W-1:0]      cmd_id,
    input  wire [`PRICE_W-1:0]   cmd_price,
    input  wire [`QTY_W-1:0]     cmd_qty,

    // Response port
    output reg                   rsp_valid,
    output reg                   rsp_found,
    output reg                   rsp_full,
    output reg  [`BIDX_W-1:0]    rsp_idx,
    output reg  [`ID_W-1:0]      rsp_id,
    output reg  [`PRICE_W-1:0]   rsp_price,
    output reg  [`QTY_W-1:0]     rsp_qty,

    // Status (combinational)
    output wire [`BIDX_W:0]      buy_count,
    output wire [`BIDX_W:0]      sell_count,
    output wire                  buy_empty,
    output wire                  sell_empty,
    output wire                  buy_full,
    output wire                  sell_full
);

    // BUY side storage
    reg                  buy_valid [`BOOK_DEPTH-1:0];
    reg [`ID_W-1:0]      buy_id    [`BOOK_DEPTH-1:0];
    reg [`PRICE_W-1:0]   buy_price [`BOOK_DEPTH-1:0];
    reg [`QTY_W-1:0]     buy_qty   [`BOOK_DEPTH-1:0];
    reg [31:0]           buy_seq   [`BOOK_DEPTH-1:0];

    // SELL side storage
    reg                  sell_valid [`BOOK_DEPTH-1:0];
    reg [`ID_W-1:0]      sell_id    [`BOOK_DEPTH-1:0];
    reg [`PRICE_W-1:0]   sell_price [`BOOK_DEPTH-1:0];
    reg [`QTY_W-1:0]     sell_qty   [`BOOK_DEPTH-1:0];
    reg [31:0]           sell_seq   [`BOOK_DEPTH-1:0];

    // Sequence counter (incremented on every successful INSERT)
    reg [31:0] seq_counter;

    // Order counts
    reg [`BIDX_W:0] buy_count_r;
    reg [`BIDX_W:0] sell_count_r;

    assign buy_count  = buy_count_r;
    assign sell_count = sell_count_r;
    assign buy_empty  = (buy_count_r  == {(`BIDX_W+1){1'b0}});
    assign sell_empty = (sell_count_r == {(`BIDX_W+1){1'b0}});
    assign buy_full   = (buy_count_r  == `BOOK_DEPTH);
    assign sell_full  = (sell_count_r == `BOOK_DEPTH);

    // FSM state encoding
    localparam S_IDLE       = 3'd0;
    localparam S_SCAN       = 3'd1;   // OP_FIND_BEST or OP_INSERT scan
    localparam S_POST_SCAN  = 3'd2;   // act on scan result
    localparam S_UPDATE     = 3'd3;   // OP_UPDATE direct slot access
    localparam S_RESPOND    = 3'd4;   // pulse rsp_valid for 1 cycle

    reg [2:0] state;

    // Latched command fields
    reg [1:0]           latched_op;
    reg                 latched_side;
    reg [`BIDX_W-1:0]   latched_idx;
    reg [`ID_W-1:0]     latched_id;
    reg [`PRICE_W-1:0]  latched_price;
    reg [`QTY_W-1:0]    latched_qty;

    // Scan state
    reg [`BIDX_W-1:0]   scan_idx;     // current slot being checked
    // FIND_BEST tracking
    reg                 scan_found;
    reg [`PRICE_W-1:0]  scan_best_price;
    reg [31:0]          scan_best_seq;
    reg [`BIDX_W-1:0]   scan_best_idx;
    reg [`ID_W-1:0]     scan_best_id;
    reg [`QTY_W-1:0]    scan_best_qty;

    // Response registers (driven in S_POST_SCAN / S_UPDATE before S_RESPOND)
    reg rsp_found_r;
    reg rsp_full_r;
    reg [`BIDX_W-1:0]  rsp_idx_r;
    reg [`ID_W-1:0]    rsp_id_r;
    reg [`PRICE_W-1:0] rsp_price_r;
    reg [`QTY_W-1:0]   rsp_qty_r;

    // Integer for reset loop
    integer i;

    // Main FSM
    always @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            cmd_ready   <= 1'b1;
            rsp_valid   <= 1'b0;
            rsp_found   <= 1'b0;
            rsp_full    <= 1'b0;
            rsp_idx     <= {`BIDX_W{1'b0}};
            rsp_id      <= {`ID_W{1'b0}};
            rsp_price   <= {`PRICE_W{1'b0}};
            rsp_qty     <= {`QTY_W{1'b0}};
            seq_counter <= 32'd0;
            buy_count_r <= {(`BIDX_W+1){1'b0}};
            sell_count_r<= {(`BIDX_W+1){1'b0}};
            scan_idx    <= {`BIDX_W{1'b0}};
            scan_found  <= 1'b0;
            latched_op  <= 2'd0;
            latched_side<= 1'b0;
            latched_idx <= {`BIDX_W{1'b0}};
            latched_id  <= {`ID_W{1'b0}};
            latched_price<= {`PRICE_W{1'b0}};
            latched_qty <= {`QTY_W{1'b0}};
            rsp_found_r <= 1'b0;
            rsp_full_r  <= 1'b0;
            rsp_idx_r   <= {`BIDX_W{1'b0}};
            rsp_id_r    <= {`ID_W{1'b0}};
            rsp_price_r <= {`PRICE_W{1'b0}};
            rsp_qty_r   <= {`QTY_W{1'b0}};
            for (i = 0; i < `BOOK_DEPTH; i = i + 1) begin
                buy_valid[i]  <= 1'b0;
                buy_id[i]     <= {`ID_W{1'b0}};
                buy_price[i]  <= {`PRICE_W{1'b0}};
                buy_qty[i]    <= {`QTY_W{1'b0}};
                buy_seq[i]    <= 32'd0;
                sell_valid[i] <= 1'b0;
                sell_id[i]    <= {`ID_W{1'b0}};
                sell_price[i] <= {`PRICE_W{1'b0}};
                sell_qty[i]   <= {`QTY_W{1'b0}};
                sell_seq[i]   <= 32'd0;
            end
        end else begin
            rsp_valid <= 1'b0;   // default: no response

            case (state)
                // IDLE: wait for a command
                S_IDLE: begin
                    if (cmd_valid && cmd_ready) begin
                        // Latch command fields
                        latched_op    <= cmd_op;
                        latched_side  <= cmd_side;
                        latched_idx   <= cmd_idx;
                        latched_id    <= cmd_id;
                        latched_price <= cmd_price;
                        latched_qty   <= cmd_qty;
                        cmd_ready     <= 1'b0;   // busy

                        if (cmd_op == `OP_UPDATE) begin
                            state <= S_UPDATE;
                        end else begin
                            // OP_FIND_BEST or OP_INSERT: start scan
                            scan_idx   <= {`BIDX_W{1'b0}};
                            scan_found <= 1'b0;
                            scan_best_price <= {`PRICE_W{1'b0}};
                            scan_best_seq   <= 32'hFFFFFFFF;
                            scan_best_idx   <= {`BIDX_W{1'b0}};
                            scan_best_id    <= {`ID_W{1'b0}};
                            scan_best_qty   <= {`QTY_W{1'b0}};
                            state <= S_SCAN;
                        end
                    end
                end

                // SCAN: one slot per cycle
                // Both OP_FIND_BEST and OP_INSERT use this state.
                // For OP_FIND_BEST: track the best order seen so far.
                // For OP_INSERT:    track the first free slot seen.
                S_SCAN: begin
                    if (latched_op == `OP_FIND_BEST) begin
                        // ---- FIND_BEST ----
                        if (latched_side == `SIDE_BUY) begin
                            if (buy_valid[scan_idx]) begin
                                // BUY side: best = highest price; tie → smallest seq
                                if (!scan_found ||
                                    (buy_price[scan_idx] > scan_best_price) ||
                                    ((buy_price[scan_idx] == scan_best_price) &&
                                     (buy_seq[scan_idx] < scan_best_seq))) begin
                                    scan_found      <= 1'b1;
                                    scan_best_price <= buy_price[scan_idx];
                                    scan_best_seq   <= buy_seq[scan_idx];
                                    scan_best_idx   <= scan_idx;
                                    scan_best_id    <= buy_id[scan_idx];
                                    scan_best_qty   <= buy_qty[scan_idx];
                                end
                            end
                        end else begin
                            if (sell_valid[scan_idx]) begin
                                // SELL side: best = lowest price; tie → smallest seq
                                if (!scan_found ||
                                    (sell_price[scan_idx] < scan_best_price) ||
                                    ((sell_price[scan_idx] == scan_best_price) &&
                                     (sell_seq[scan_idx] < scan_best_seq))) begin
                                    scan_found      <= 1'b1;
                                    scan_best_price <= sell_price[scan_idx];
                                    scan_best_seq   <= sell_seq[scan_idx];
                                    scan_best_idx   <= scan_idx;
                                    scan_best_id    <= sell_id[scan_idx];
                                    scan_best_qty   <= sell_qty[scan_idx];
                                end
                            end
                        end
                    end else begin
                        // ---- INSERT: find first free slot ----
                        if (latched_side == `SIDE_BUY) begin
                            if (!buy_valid[scan_idx] && !scan_found) begin
                                scan_found    <= 1'b1;
                                scan_best_idx <= scan_idx;
                            end
                        end else begin
                            if (!sell_valid[scan_idx] && !scan_found) begin
                                scan_found    <= 1'b1;
                                scan_best_idx <= scan_idx;
                            end
                        end
                    end

                    // Advance or finish
                    if (scan_idx == (`BOOK_DEPTH - 1)) begin
                        state <= S_POST_SCAN;
                    end else begin
                        scan_idx <= scan_idx + {{(`BIDX_W-1){1'b0}},1'b1};
                    end
                end

                // POST_SCAN: act on scan results
                S_POST_SCAN: begin
                    state <= S_RESPOND;

                    if (latched_op == `OP_FIND_BEST) begin
                        rsp_found_r <= scan_found;
                        rsp_full_r  <= 1'b0;
                        rsp_idx_r   <= scan_best_idx;
                        rsp_id_r    <= scan_best_id;
                        rsp_price_r <= scan_best_price;
                        rsp_qty_r   <= scan_best_qty;
                    end else begin
                        // OP_INSERT
                        if (scan_found) begin
                            // Insert into free slot
                            if (latched_side == `SIDE_BUY) begin
                                buy_valid[scan_best_idx] <= 1'b1;
                                buy_id[scan_best_idx]    <= latched_id;
                                buy_price[scan_best_idx] <= latched_price;
                                buy_qty[scan_best_idx]   <= latched_qty;
                                buy_seq[scan_best_idx]   <= seq_counter;
                                buy_count_r              <= buy_count_r + {{`BIDX_W{1'b0}},1'b1};
                            end else begin
                                sell_valid[scan_best_idx] <= 1'b1;
                                sell_id[scan_best_idx]    <= latched_id;
                                sell_price[scan_best_idx] <= latched_price;
                                sell_qty[scan_best_idx]   <= latched_qty;
                                sell_seq[scan_best_idx]   <= seq_counter;
                                sell_count_r              <= sell_count_r + {{`BIDX_W{1'b0}},1'b1};
                            end
                            seq_counter <= seq_counter + 32'd1;
                            rsp_full_r  <= 1'b0;
                        end else begin
                            rsp_full_r <= 1'b1;   // no free slot
                        end
                        rsp_found_r <= 1'b0;
                        rsp_idx_r   <= scan_best_idx;
                        rsp_id_r    <= {`ID_W{1'b0}};
                        rsp_price_r <= {`PRICE_W{1'b0}};
                        rsp_qty_r   <= {`QTY_W{1'b0}};
                    end
                end

                // UPDATE: direct slot write (3-cycle total incl. accept+respond)
                S_UPDATE: begin
                    if (latched_side == `SIDE_BUY) begin
                        buy_qty[latched_idx] <= latched_qty;
                        if (latched_qty == {`QTY_W{1'b0}}) begin
                            buy_valid[latched_idx] <= 1'b0;
                            buy_count_r            <= buy_count_r - {{`BIDX_W{1'b0}},1'b1};
                        end
                    end else begin
                        sell_qty[latched_idx] <= latched_qty;
                        if (latched_qty == {`QTY_W{1'b0}}) begin
                            sell_valid[latched_idx] <= 1'b0;
                            sell_count_r            <= sell_count_r - {{`BIDX_W{1'b0}},1'b1};
                        end
                    end
                    rsp_found_r <= 1'b0;
                    rsp_full_r  <= 1'b0;
                    rsp_idx_r   <= latched_idx;
                    rsp_id_r    <= {`ID_W{1'b0}};
                    rsp_price_r <= {`PRICE_W{1'b0}};
                    rsp_qty_r   <= latched_qty;
                    state       <= S_RESPOND;
                end

                // RESPOND: pulse rsp_valid for exactly one cycle, then idle
                S_RESPOND: begin
                    rsp_valid <= 1'b1;
                    rsp_found <= rsp_found_r;
                    rsp_full  <= rsp_full_r;
                    rsp_idx   <= rsp_idx_r;
                    rsp_id    <= rsp_id_r;
                    rsp_price <= rsp_price_r;
                    rsp_qty   <= rsp_qty_r;
                    cmd_ready <= 1'b1;
                    state     <= S_IDLE;
                end

                default: begin
                    state     <= S_IDLE;
                    cmd_ready <= 1'b1;
                end
            endcase
        end
    end

endmodule
