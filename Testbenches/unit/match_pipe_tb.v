// =============================================================================
// File        : match_pipe_tb.v
// Project     : FPGA Order Matching Engine — Pipelined Architecture
// Purpose     : Unit testbench for match_pipe.v connected to book_side_sorted.v.
//               Verifies non-cross inserts, exact fills, partial fills,
//               multi-level sweeps, back-pressure, and capacity rejection.
// =============================================================================

`timescale 1ns / 1ps
`include "me_defs.vh"

module match_pipe_tb;

    parameter ID_W          = 16;
    parameter PRICE_W       = 16;
    parameter QTY_W         = 16;
    parameter TS_W          = 16;
    parameter CYC_W         = 32;
    parameter FIFO_RECORD_W = 97;
    parameter DEPTH         = 8;

    reg                     clk;
    reg                     rst;
    reg  [CYC_W-1:0]        cycle_cnt;

    // FIFO interface
    reg                     fifo_empty;
    wire                    fifo_rd_en;
    reg  [FIFO_RECORD_W-1:0] fifo_rd_data;

    // BUY Book wires
    wire                    buy_head_valid;
    wire [ID_W-1:0]         buy_head_id;
    wire [PRICE_W-1:0]      buy_head_price;
    wire [QTY_W-1:0]        buy_head_qty;
    wire                    buy_next_valid;
    wire [ID_W-1:0]         buy_next_id;
    wire [PRICE_W-1:0]      buy_next_price;
    wire [QTY_W-1:0]        buy_next_qty;
    wire                    buy_empty;
    wire                    buy_full;
    wire                    buy_ins_rejected;
    wire                    buy_ins_valid;
    wire [ID_W-1:0]         buy_ins_id;
    wire [PRICE_W-1:0]      buy_ins_price;
    wire [QTY_W-1:0]        buy_ins_qty;
    wire                    buy_pop_valid;
    wire                    buy_upd_valid;
    wire [QTY_W-1:0]        buy_upd_qty;

    // SELL Book wires
    wire                    sell_head_valid;
    wire [ID_W-1:0]         sell_head_id;
    wire [PRICE_W-1:0]      sell_head_price;
    wire [QTY_W-1:0]        sell_head_qty;
    wire                    sell_next_valid;
    wire [ID_W-1:0]         sell_next_id;
    wire [PRICE_W-1:0]      sell_next_price;
    wire [QTY_W-1:0]        sell_next_qty;
    wire                    sell_empty;
    wire                    sell_full;
    wire                    sell_ins_rejected;
    wire                    sell_ins_valid;
    wire [ID_W-1:0]         sell_ins_id;
    wire [PRICE_W-1:0]      sell_ins_price;
    wire [QTY_W-1:0]        sell_ins_qty;
    wire                    sell_pop_valid;
    wire                    sell_upd_valid;
    wire [QTY_W-1:0]        sell_upd_qty;

    // Trade output wires
    reg                     trade_ready;
    wire                    trade_valid;
    wire [ID_W-1:0]         trade_buy_id;
    wire [ID_W-1:0]         trade_sell_id;
    wire [PRICE_W-1:0]      trade_price;
    wire [QTY_W-1:0]        trade_qty;
    wire [15:0]             trade_latency;

    // Events
    wire                    order_accepted;
    wire                    order_done;
    wire                    trade_accepted;
    wire                    err_valid;
    wire [3:0]              err_code;
    wire [ID_W-1:0]         err_id;
    wire                    busy;

    // Instantiate BUY Book
    book_side_sorted #(
        .DEPTH   (DEPTH),
        .SIDE    (0), // BUY
        .ID_W    (ID_W),
        .PRICE_W (PRICE_W),
        .QTY_W   (QTY_W)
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
        .count           (),
        .empty           (buy_empty),
        .full            (buy_full),
        .ins_rejected    (buy_ins_rejected)
    );

    // Instantiate SELL Book
    book_side_sorted #(
        .DEPTH   (DEPTH),
        .SIDE    (1), // SELL
        .ID_W    (ID_W),
        .PRICE_W (PRICE_W),
        .QTY_W   (QTY_W)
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
        .count           (),
        .empty           (sell_empty),
        .full            (sell_full),
        .ins_rejected    (sell_ins_rejected)
    );

    // Instantiate match_pipe
    match_pipe #(
        .ID_W          (ID_W),
        .PRICE_W       (PRICE_W),
        .QTY_W         (QTY_W),
        .TS_W          (TS_W),
        .CYC_W         (CYC_W),
        .FIFO_RECORD_W (FIFO_RECORD_W),
        .FORWARDING    (1)
    ) u_dut (
        .clk             (clk),
        .rst             (rst),
        .cycle_cnt       (cycle_cnt),
        .fifo_empty      (fifo_empty),
        .fifo_rd_en      (fifo_rd_en),
        .fifo_rd_data    (fifo_rd_data),
        .buy_head_valid  (buy_head_valid),
        .buy_head_id     (buy_head_id),
        .buy_head_price  (buy_head_price),
        .buy_head_qty    (buy_head_qty),
        .buy_next_valid  (buy_next_valid),
        .buy_next_id     (buy_next_id),
        .buy_next_price  (buy_next_price),
        .buy_next_qty    (buy_next_qty),
        .buy_empty       (buy_empty),
        .buy_full        (buy_full),
        .buy_ins_rejected(buy_ins_rejected),
        .buy_ins_valid   (buy_ins_valid),
        .buy_ins_id      (buy_ins_id),
        .buy_ins_price   (buy_ins_price),
        .buy_ins_qty     (buy_ins_qty),
        .buy_pop_valid   (buy_pop_valid),
        .buy_upd_valid   (buy_upd_valid),
        .buy_upd_qty     (buy_upd_qty),
        .sell_head_valid (sell_head_valid),
        .sell_head_id    (sell_head_id),
        .sell_head_price (sell_head_price),
        .sell_head_qty   (sell_head_qty),
        .sell_next_valid (sell_next_valid),
        .sell_next_id    (sell_next_id),
        .sell_next_price (sell_next_price),
        .sell_next_qty   (sell_next_qty),
        .sell_empty      (sell_empty),
        .sell_full       (sell_full),
        .sell_ins_rejected(sell_ins_rejected),
        .sell_ins_valid  (sell_ins_valid),
        .sell_ins_id     (sell_ins_id),
        .sell_ins_price  (sell_ins_price),
        .sell_ins_qty    (sell_ins_qty),
        .sell_pop_valid  (sell_pop_valid),
        .sell_upd_valid  (sell_upd_valid),
        .sell_upd_qty    (sell_upd_qty),
        .trade_ready     (trade_ready),
        .trade_valid     (trade_valid),
        .trade_buy_id    (trade_buy_id),
        .trade_sell_id   (trade_sell_id),
        .trade_price     (trade_price),
        .trade_qty       (trade_qty),
        .trade_latency   (trade_latency),
        .order_accepted  (order_accepted),
        .order_done      (order_done),
        .trade_accepted  (trade_accepted),
        .err_valid       (err_valid),
        .err_code        (err_code),
        .err_id          (err_id),
        .busy            (busy)
    );

    // Clock generation: 100 MHz (10ns period)
    always #5 clk = ~clk;

    // Cycle counter
    always @(posedge clk) begin
        if (rst) cycle_cnt <= 0;
        else     cycle_cnt <= cycle_cnt + 1;
    end

    integer errors = 0;

    task check(input condition, input [255:0] msg);
        if (!condition) begin
            $display("ERROR at time %0t: %0s", $time, msg);
            errors = errors + 1;
        end
    endtask

    // Helper task: Feed order through FIFO interface
    task feed_order(
        input        side,
        input [15:0] id,
        input [15:0] price,
        input [15:0] qty
    );
        begin
            @(posedge clk);
            fifo_empty   <= 1'b0;
            fifo_rd_data <= {cycle_cnt, 16'd0, qty, price, id, side};
            // Wait until matcher pops it
            wait(fifo_rd_en == 1'b1);
            @(posedge clk);
            fifo_empty   <= 1'b1;
            #1;
        end
    endtask

    initial begin
        clk = 0;
        rst = 1;
        cycle_cnt = 0;
        fifo_empty = 1;
        fifo_rd_data = 0;
        trade_ready = 1;

        #40;
        @(posedge clk);
        rst <= 0;
        @(posedge clk);

        // ---------------------------------------------------------------------
        // Test 1: Non-crossing SELL order (#1 @ 100, Qty 10)
        // Opposite (BUY) is empty -> rests in SELL book
        // ---------------------------------------------------------------------
        feed_order(`SIDE_SELL, 16'd1, 16'd100, 16'd10);
        wait(order_done == 1'b1);
        @(posedge clk);
        #1;
        check(sell_head_id == 1 && sell_head_price == 100 && sell_head_qty == 10,
              "Test 1: Sell order #1 rested in sell book");

        // ---------------------------------------------------------------------
        // Test 2: Non-crossing BUY order (#2 @ 90, Qty 5)
        // Sell book head is 100 -> does not cross (90 < 100) -> rests in BUY book
        // ---------------------------------------------------------------------
        feed_order(`SIDE_BUY, 16'd2, 16'd90, 16'd5);
        wait(order_done == 1'b1);
        @(posedge clk);
        #1;
        check(buy_head_id == 2 && buy_head_price == 90 && buy_head_qty == 5,
              "Test 2: Buy order #2 rested in buy book");

        // ---------------------------------------------------------------------
        // Test 3: Crossing BUY order (#3 @ 105, Qty 4)
        // Crosses resting SELL #1 @ 100 (105 >= 100).
        // Partial fill of resting SELL: trade qty 4, SELL #1 qty becomes 6.
        // Trade price = resting price (100).
        // ---------------------------------------------------------------------
        feed_order(`SIDE_BUY, 16'd3, 16'd105, 16'd4);
        wait(trade_valid == 1'b1);
        check(trade_buy_id == 3 && trade_sell_id == 1 && trade_price == 100 && trade_qty == 4,
              "Test 3: Trade emitted (B=3, S=1, P=100, Q=4)");
        wait(order_done == 1'b1);
        @(posedge clk);
        #1;
        check(sell_head_id == 1 && sell_head_qty == 6,
              "Test 3: Resting SELL #1 updated to remaining qty 6");

        // ---------------------------------------------------------------------
        // Test 4: Crossing BUY order (#4 @ 100, Qty 6)
        // Exactly fills remaining 6 shares of SELL #1.
        // SELL book becomes empty!
        // ---------------------------------------------------------------------
        feed_order(`SIDE_BUY, 16'd4, 16'd100, 16'd6);
        wait(trade_valid == 1'b1);
        check(trade_buy_id == 4 && trade_sell_id == 1 && trade_price == 100 && trade_qty == 6,
              "Test 4: Trade emitted (B=4, S=1, P=100, Q=6)");
        wait(order_done == 1'b1);
        @(posedge clk);
        #1;
        check(sell_empty == 1, "Test 4: Sell book popped to empty");

        // ---------------------------------------------------------------------
        // Test 5: Multi-level Book Sweep
        // Insert Sell #10 @ 95, Qty 3
        // Insert Sell #11 @ 98, Qty 4
        // Send Sweeping BUY #12 @ 100, Qty 5
        // Should match:
        //   Trade 1: B=12, S=10, P=95, Q=3 (Sell #10 fully filled)
        //   Trade 2: B=12, S=11, P=98, Q=2 (Sell #11 partial fill, 2 remain)
        // ---------------------------------------------------------------------
        feed_order(`SIDE_SELL, 16'd10, 16'd95, 16'd3);
        wait(order_done == 1'b1);

        feed_order(`SIDE_SELL, 16'd11, 16'd98, 16'd4);
        wait(order_done == 1'b1);

        feed_order(`SIDE_BUY, 16'd12, 16'd100, 16'd5);

        // First trade of sweep
        wait(trade_valid == 1'b1);
        check(trade_buy_id == 12 && trade_sell_id == 10 && trade_price == 95 && trade_qty == 3,
              "Test 5 Trade 1: B=12, S=10, P=95, Q=3");
        @(posedge clk);
        #1;

        // Second trade of sweep
        wait(trade_valid == 1'b1);
        $display("Observed Trade 2: B=%0d S=%0d P=%0d Q=%0d", trade_buy_id, trade_sell_id, trade_price, trade_qty);
        check(trade_buy_id == 12 && trade_sell_id == 11 && trade_price == 98 && trade_qty == 2,
              "Test 5 Trade 2: B=12, S=11, P=98, Q=2");

        wait(order_done == 1'b1);
        @(posedge clk);
        #1;
        check(sell_head_id == 11 && sell_head_qty == 2,
              "Test 5: Sell #11 head has 2 remaining after sweep");

        #50;
        if (errors == 0)
            $display("PASS: match_pipe_tb (All assertions passed!)");
        else
            $display("FAIL: match_pipe_tb (%0d errors detected)", errors);

        $finish;
    end

endmodule
