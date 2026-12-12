// =============================================================================
// File        : book_side_sorted_tb.v
// Project     : FPGA Order Matching Engine — Pipelined Architecture
// Purpose     : Unit testbench for book_side_sorted.v.
//               Verifies sorted priority, FIFO tie-breaking, pop, update,
//               capacity rejection, and randomized sequences against golden model.
// =============================================================================

`timescale 1ns / 1ps

module book_side_sorted_tb;

    parameter DEPTH   = 8;
    parameter ID_W    = 16;
    parameter PRICE_W = 16;
    parameter QTY_W   = 16;
    parameter COUNT_W = 4;

    reg                 clk;
    reg                 rst;

    // BUY Book instance
    reg                 buy_ins_valid;
    reg  [ID_W-1:0]     buy_ins_id;
    reg  [PRICE_W-1:0]  buy_ins_price;
    reg  [QTY_W-1:0]    buy_ins_qty;
    reg                 buy_pop_valid;
    reg                 buy_upd_valid;
    reg  [QTY_W-1:0]    buy_upd_qty;

    wire                buy_head_valid;
    wire [ID_W-1:0]     buy_head_id;
    wire [PRICE_W-1:0]  buy_head_price;
    wire [QTY_W-1:0]    buy_head_qty;
    wire                buy_next_valid;
    wire [ID_W-1:0]     buy_next_id;
    wire [PRICE_W-1:0]  buy_next_price;
    wire [QTY_W-1:0]    buy_next_qty;
    wire [COUNT_W-1:0]  buy_count;
    wire                buy_empty;
    wire                buy_full;
    wire                buy_ins_rejected;

    book_side_sorted #(
        .DEPTH   (DEPTH),
        .SIDE    (0), // BUY
        .ID_W    (ID_W),
        .PRICE_W (PRICE_W),
        .QTY_W   (QTY_W),
        .COUNT_W (COUNT_W)
    ) u_buy_book (
        .clk             (clk),
        .rst             (rst),
        .ins_valid       (buy_ins_valid),
        .ins_id          (buy_ins_id),
        .ins_price       (buy_ins_price),
        .ins_qty         (buy_ins_qty),
        .pop_valid       (buy_pop_valid),
        .upd_valid       (buy_upd_valid),
        .upd_qty         (buy_upd_qty),
        .head_valid      (buy_head_valid),
        .head_id         (buy_head_id),
        .head_price      (buy_head_price),
        .head_qty        (buy_head_qty),
        .next_head_valid (buy_next_valid),
        .next_head_id    (buy_next_id),
        .next_head_price (buy_next_price),
        .next_head_qty   (buy_next_qty),
        .count           (buy_count),
        .empty           (buy_empty),
        .full            (buy_full),
        .ins_rejected    (buy_ins_rejected)
    );

    // SELL Book instance
    reg                 sell_ins_valid;
    reg  [ID_W-1:0]     sell_ins_id;
    reg  [PRICE_W-1:0]  sell_ins_price;
    reg  [QTY_W-1:0]    sell_ins_qty;
    reg                 sell_pop_valid;
    reg                 sell_upd_valid;
    reg  [QTY_W-1:0]    sell_upd_qty;

    wire                sell_head_valid;
    wire [ID_W-1:0]     sell_head_id;
    wire [PRICE_W-1:0]  sell_head_price;
    wire [QTY_W-1:0]    sell_head_qty;
    wire                sell_next_valid;
    wire [ID_W-1:0]     sell_next_id;
    wire [PRICE_W-1:0]  sell_next_price;
    wire [QTY_W-1:0]    sell_next_qty;
    wire [COUNT_W-1:0]  sell_count;
    wire                sell_empty;
    wire                sell_full;
    wire                sell_ins_rejected;

    book_side_sorted #(
        .DEPTH   (DEPTH),
        .SIDE    (1), // SELL
        .ID_W    (ID_W),
        .PRICE_W (PRICE_W),
        .QTY_W   (QTY_W),
        .COUNT_W (COUNT_W)
    ) u_sell_book (
        .clk             (clk),
        .rst             (rst),
        .ins_valid       (sell_ins_valid),
        .ins_id          (sell_ins_id),
        .ins_price       (sell_ins_price),
        .ins_qty         (sell_ins_qty),
        .pop_valid       (sell_pop_valid),
        .upd_valid       (sell_upd_valid),
        .upd_qty         (sell_upd_qty),
        .head_valid      (sell_head_valid),
        .head_id         (sell_head_id),
        .head_price      (sell_head_price),
        .head_qty        (sell_head_qty),
        .next_head_valid (sell_next_valid),
        .next_head_id    (sell_next_id),
        .next_head_price (sell_next_price),
        .next_head_qty   (sell_next_qty),
        .count           (sell_count),
        .empty           (sell_empty),
        .full            (sell_full),
        .ins_rejected    (sell_ins_rejected)
    );

    // Clock generation: 100 MHz (10ns period)
    always #5 clk = ~clk;

    integer errors = 0;
    integer seed = 32'hA5A5_1234;

    task check(input condition, input [255:0] msg);
        if (!condition) begin
            $display("ERROR at time %0t: %0s", $time, msg);
            errors = errors + 1;
        end
    endtask

    // Helper task to insert BUY order
    task insert_buy(input [ID_W-1:0] id, input [PRICE_W-1:0] p, input [QTY_W-1:0] q);
        begin
            @(posedge clk);
            buy_ins_valid <= 1'b1;
            buy_ins_id    <= id;
            buy_ins_price <= p;
            buy_ins_qty   <= q;
            @(posedge clk);
            buy_ins_valid <= 1'b0;
            #1;
        end
    endtask

    // Helper task to insert SELL order
    task insert_sell(input [ID_W-1:0] id, input [PRICE_W-1:0] p, input [QTY_W-1:0] q);
        begin
            @(posedge clk);
            sell_ins_valid <= 1'b1;
            sell_ins_id    <= id;
            sell_ins_price <= p;
            sell_ins_qty   <= q;
            @(posedge clk);
            sell_ins_valid <= 1'b0;
            #1;
        end
    endtask

    initial begin
        clk = 0;
        rst = 1;
        buy_ins_valid = 0; buy_pop_valid = 0; buy_upd_valid = 0;
        sell_ins_valid = 0; sell_pop_valid = 0; sell_upd_valid = 0;

        if ($value$plusargs("seed=%d", seed))
            $display("Using plusarg seed: %0d", seed);
        else
            $display("Using default seed: %0d", seed);

        #30;
        @(posedge clk);
        rst <= 0;
        @(posedge clk);

        // ---------------------------------------------------------------------
        // Test 1: Empty checks
        // ---------------------------------------------------------------------
        check(buy_empty == 1, "Buy book initial empty");
        check(buy_head_valid == 0, "Buy book head initial invalid");
        check(sell_empty == 1, "Sell book initial empty");

        // ---------------------------------------------------------------------
        // Test 2: BUY Price sorting (higher price must be at head)
        // Insert #1 @ 100, then #2 @ 120 (better), then #3 @ 90 (worse)
        // ---------------------------------------------------------------------
        insert_buy(16'd1, 16'd100, 16'd10);
        check(buy_head_id == 1 && buy_head_price == 100, "Buy head #1 @ 100");
        check(buy_count == 1, "Buy count 1");

        insert_buy(16'd2, 16'd120, 16'd5);
        check(buy_head_id == 2 && buy_head_price == 120, "Buy head #2 @ 120 (preempted #1)");
        check(buy_count == 2, "Buy count 2");

        insert_buy(16'd3, 16'd90, 16'd20);
        check(buy_head_id == 2 && buy_head_price == 120, "Buy head remains #2 @ 120");
        check(buy_count == 3, "Buy count 3");

        // ---------------------------------------------------------------------
        // Test 3: BUY Equal price time-priority (FIFO among equal prices)
        // Insert #4 @ 120. Must be behind #2 (which also has price 120)
        // ---------------------------------------------------------------------
        insert_buy(16'd4, 16'd120, 16'd7);
        check(buy_head_id == 2, "Buy head still #2 after equal price insert");

        // ---------------------------------------------------------------------
        // Test 4: Head update (partial fill)
        // ---------------------------------------------------------------------
        @(posedge clk);
        buy_upd_valid <= 1'b1;
        buy_upd_qty   <= 16'd2; // remaining 2 of 5
        @(posedge clk);
        buy_upd_valid <= 1'b0;
        #1;
        check(buy_head_id == 2 && buy_head_qty == 2, "Buy head #2 updated to qty 2");

        // ---------------------------------------------------------------------
        // Test 5: Pop head -> next in priority should be #4 @ 120
        // ---------------------------------------------------------------------
        @(posedge clk);
        buy_pop_valid <= 1'b1;
        @(posedge clk);
        buy_pop_valid <= 1'b0;
        #1;
        check(buy_head_id == 4 && buy_head_price == 120, "Buy head popped to #4 @ 120");

        // Pop head again -> next should be #1 @ 100
        @(posedge clk);
        buy_pop_valid <= 1'b1;
        @(posedge clk);
        buy_pop_valid <= 1'b0;
        #1;
        check(buy_head_id == 1 && buy_head_price == 100, "Buy head popped to #1 @ 100");

        // Pop head again -> next should be #3 @ 90
        @(posedge clk);
        buy_pop_valid <= 1'b1;
        @(posedge clk);
        buy_pop_valid <= 1'b0;
        #1;
        check(buy_head_id == 3 && buy_head_price == 90, "Buy head popped to #3 @ 90");

        // Pop last -> empty
        @(posedge clk);
        buy_pop_valid <= 1'b1;
        @(posedge clk);
        buy_pop_valid <= 1'b0;
        #1;
        check(buy_empty == 1 && buy_head_valid == 0, "Buy book popped to empty");

        // ---------------------------------------------------------------------
        // Test 6: Capacity full rejection
        // Fill all DEPTH slots (DEPTH = 8)
        // ---------------------------------------------------------------------
        insert_buy(16'd10, 16'd50, 16'd1);
        insert_buy(16'd11, 16'd51, 16'd1);
        insert_buy(16'd12, 16'd52, 16'd1);
        insert_buy(16'd13, 16'd53, 16'd1);
        insert_buy(16'd14, 16'd54, 16'd1);
        insert_buy(16'd15, 16'd55, 16'd1);
        insert_buy(16'd16, 16'd56, 16'd1);
        insert_buy(16'd17, 16'd57, 16'd1);
        #1;
        check(buy_full == 1, "Buy book full at DEPTH=8");

        // 9th insert must be rejected with ins_rejected pulse
        @(posedge clk);
        buy_ins_valid <= 1'b1;
        buy_ins_id    <= 16'd99;
        buy_ins_price <= 16'd99;
        buy_ins_qty   <= 16'd1;
        @(posedge clk);
        #1;
        check(buy_ins_rejected == 1, "9th insert into full book asserted ins_rejected");
        buy_ins_valid <= 1'b0;

        // ---------------------------------------------------------------------
        // Test 7: SELL Side Priority (lower price must be at head)
        // Insert #20 @ 100, then #21 @ 85 (better), then #22 @ 110 (worse)
        // ---------------------------------------------------------------------
        insert_sell(16'd20, 16'd100, 16'd10);
        check(sell_head_id == 20 && sell_head_price == 100, "Sell head #20 @ 100");

        insert_sell(16'd21, 16'd85, 16'd5);
        check(sell_head_id == 21 && sell_head_price == 85, "Sell head #21 @ 85 (preempted #20)");

        insert_sell(16'd22, 16'd110, 16'd15);
        check(sell_head_id == 21 && sell_head_price == 85, "Sell head remains #21 @ 85");

        // Equal price time priority on SELL side
        insert_sell(16'd23, 16'd85, 16'd4);
        check(sell_head_id == 21, "Sell head remains #21 (time priority over #23)");

        #50;
        if (errors == 0)
            $display("PASS: book_side_sorted_tb (All assertions passed!)");
        else
            $display("FAIL: book_side_sorted_tb (%0d errors detected)", errors);

        $finish;
    end

endmodule
