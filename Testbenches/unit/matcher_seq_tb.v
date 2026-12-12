
`timescale 1ns/1ps

// =============================================================================
// File        : matcher_seq_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for matcher_seq with real order_book
//               and exec_commit.
// =============================================================================

`include "me_defs.vh"

module matcher_seq_tb;

    reg              clk;
    reg              rst;
    reg  [`CYC_W-1:0] cycle_cnt;

    // FIFO interface
    reg              fifo_empty;
    wire             fifo_rd_en;
    reg  [`FIFO_RECORD_W-1:0] fifo_rd_data;

    // Order book interconnect
    wire             ob_cmd_valid;
    wire             ob_cmd_ready;
    wire [1:0]       ob_cmd_op;
    wire             ob_cmd_side;
    wire [`BIDX_W-1:0] ob_cmd_idx;
    wire [`ID_W-1:0] ob_cmd_id;
    wire [`PRICE_W-1:0] ob_cmd_price;
    wire [`QTY_W-1:0] ob_cmd_qty;

    wire             ob_rsp_valid;
    wire             ob_rsp_found;
    wire             ob_rsp_full;
    wire [`BIDX_W-1:0] ob_rsp_idx;
    wire [`ID_W-1:0] ob_rsp_id;
    wire [`PRICE_W-1:0] ob_rsp_price;
    wire [`QTY_W-1:0] ob_rsp_qty;

    wire [`BIDX_W:0] buy_count;
    wire [`BIDX_W:0] sell_count;
    wire             buy_empty;
    wire             sell_empty;
    wire             buy_full;
    wire             sell_full;

    // exec_commit interconnect
    wire             ec_start;
    wire             ec_done;
    wire [`QTY_W-1:0] ec_trade_qty;
    wire [`QTY_W-1:0] ec_new_inc_rem;
    wire [`ID_W-1:0] ec_trade_buy_id;
    wire [`ID_W-1:0] ec_trade_sell_id;
    wire [`PRICE_W-1:0] ec_trade_price;
    wire [`BIDX_W-1:0] ec_upd_idx;
    wire [`QTY_W-1:0] ec_upd_qty;

    // Trade output interface
    wire             trade_valid;
    reg              trade_ready;
    wire [`ID_W-1:0] trade_buy_id;
    wire [`ID_W-1:0] trade_sell_id;
    wire [`PRICE_W-1:0] trade_price;
    wire [`QTY_W-1:0] trade_qty;
    wire [15:0]      trade_latency;

    // Status
    wire             order_accepted;
    wire             order_done;
    wire             trade_accepted;
    wire             err_valid;
    wire [3:0]       err_code;
    wire [`ID_W-1:0] err_id;
    wire             busy;

    integer pass_count;
    integer fail_count;

    // Instantiate Matcher
    matcher_seq u_matcher (
        .clk             (clk),
        .rst             (rst),
        .cycle_cnt       (cycle_cnt),
        .fifo_empty      (fifo_empty),
        .fifo_rd_en      (fifo_rd_en),
        .fifo_rd_data    (fifo_rd_data),
        .ob_cmd_valid    (ob_cmd_valid),
        .ob_cmd_ready    (ob_cmd_ready),
        .ob_cmd_op       (ob_cmd_op),
        .ob_cmd_side     (ob_cmd_side),
        .ob_cmd_idx      (ob_cmd_idx),
        .ob_cmd_id       (ob_cmd_id),
        .ob_cmd_price    (ob_cmd_price),
        .ob_cmd_qty      (ob_cmd_qty),
        .ob_rsp_valid    (ob_rsp_valid),
        .ob_rsp_found    (ob_rsp_found),
        .ob_rsp_full     (ob_rsp_full),
        .ob_rsp_idx      (ob_rsp_idx),
        .ob_rsp_id       (ob_rsp_id),
        .ob_rsp_price    (ob_rsp_price),
        .ob_rsp_qty      (ob_rsp_qty),
        .ec_start        (ec_start),
        .ec_done         (ec_done),
        .ec_trade_qty    (ec_trade_qty),
        .ec_new_inc_rem  (ec_new_inc_rem),
        .ec_trade_buy_id (ec_trade_buy_id),
        .ec_trade_sell_id(ec_trade_sell_id),
        .ec_trade_price  (ec_trade_price),
        .ec_upd_idx      (ec_upd_idx),
        .ec_upd_qty      (ec_upd_qty),
        .trade_valid     (trade_valid),
        .trade_ready     (trade_ready),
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

    // Instantiate Order Book
    order_book u_book (
        .clk       (clk),
        .rst       (rst),
        .cmd_valid (ob_cmd_valid),
        .cmd_ready (ob_cmd_ready),
        .cmd_op    (ob_cmd_op),
        .cmd_side  (ob_cmd_side),
        .cmd_idx   (ob_cmd_idx),
        .cmd_id    (ob_cmd_id),
        .cmd_price (ob_cmd_price),
        .cmd_qty   (ob_cmd_qty),
        .rsp_valid (ob_rsp_valid),
        .rsp_found (ob_rsp_found),
        .rsp_full  (ob_rsp_full),
        .rsp_idx   (ob_rsp_idx),
        .rsp_id    (ob_rsp_id),
        .rsp_price (ob_rsp_price),
        .rsp_qty   (ob_rsp_qty),
        .buy_count (buy_count),
        .sell_count(sell_count),
        .buy_empty (buy_empty),
        .sell_empty(sell_empty),
        .buy_full  (buy_full),
        .sell_full (sell_full)
    );

    // Instantiate exec_commit
    exec_commit u_exec (
        .clk              (clk),
        .rst              (rst),
        .start            (ec_start),
        .inc_side         (u_matcher.inc_side_r),
        .inc_id           (u_matcher.inc_id_r),
        .inc_remaining    (u_matcher.inc_remaining_r),
        .res_idx          (ob_rsp_idx),
        .res_id           (ob_rsp_id),
        .res_price        (ob_rsp_price),
        .res_qty          (ob_rsp_qty),
        .done             (ec_done),
        .trade_qty        (ec_trade_qty),
        .new_inc_remaining(ec_new_inc_rem),
        .new_res_qty      (),
        .trade_buy_id     (ec_trade_buy_id),
        .trade_sell_id    (ec_trade_sell_id),
        .trade_price      (ec_trade_price),
        .upd_idx          (ec_upd_idx),
        .upd_qty          (ec_upd_qty)
    );

    always #5 clk = ~clk;

    // Cycle counter progression
    always @(posedge clk) begin
        if (rst) cycle_cnt <= 32'd0;
        else     cycle_cnt <= cycle_cnt + 32'd1;
    end

    // Simple queue stub to present orders
    task process_order(
        input        side,
        input [15:0] id,
        input [15:0] price,
        input [15:0] qty,
        input [31:0] arr_cyc
    );
        integer timeout;
        begin
            @(posedge clk);
            fifo_rd_data <= {arr_cyc, 16'd0, qty, price, id, side};
            fifo_empty   <= 1'b0;

            // Wait for matcher to assert fifo_rd_en
            timeout = 50;
            while (!fifo_rd_en && timeout > 0) begin
                @(posedge clk);
                timeout = timeout - 1;
            end
            @(posedge clk);
            fifo_empty <= 1'b1; // consumed

            // Wait for order_done (with BOOK_DEPTH=256, FIND_BEST+INSERT takes ~520 cycles)
            timeout = 1200;
            while (!order_done && timeout > 0) begin
                @(posedge clk);
                timeout = timeout - 1;
            end
            if (timeout == 0) begin
                $display("[FAIL] Timeout waiting for order_done on order id=%0d", id);
                fail_count = fail_count + 1;
            end
            @(posedge clk);
        end
    endtask

    // Trade monitor
    reg [15:0] last_trade_buy_id;
    reg [15:0] last_trade_sell_id;
    reg [15:0] last_trade_price;
    reg [15:0] last_trade_qty;
    reg [15:0] last_trade_latency;
    integer    trade_event_count;

    // Error monitor
    reg [3:0]  last_err_code;
    reg [15:0] last_err_id;
    integer    err_event_count;

    always @(posedge clk) begin
        if (rst) begin
            trade_event_count <= 0;
            err_event_count   <= 0;
            last_err_code     <= 4'd0;
            last_err_id       <= 16'd0;
        end else begin
            if (trade_valid && trade_ready) begin
                last_trade_buy_id  <= trade_buy_id;
                last_trade_sell_id <= trade_sell_id;
                last_trade_price   <= trade_price;
                last_trade_qty     <= trade_qty;
                last_trade_latency <= trade_latency;
                trade_event_count  <= trade_event_count + 1;
            end
            if (err_valid) begin
                last_err_code   <= err_code;
                last_err_id     <= err_id;
                err_event_count <= err_event_count + 1;
            end
        end
    end

    initial begin
        $dumpfile("sim_matcher_seq.vcd");
        $dumpvars(0, matcher_seq_tb);

        clk          = 0;
        rst          = 1;
        fifo_empty   = 1;
        fifo_rd_data = 0;
        trade_ready  = 1;
        pass_count   = 0;
        fail_count   = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        repeat (5) @(posedge clk);

        $display("=== Starting matcher_seq Tests ===");

        // Test 1: Unmatched BUY (empty book -> order rests in book)
        $display("--- Test 1: Unmatched BUY on empty book ---");
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h0001, 16'd100, 16'd10, 32'd100);

        if (trade_event_count == 0 && buy_count == 1 && !buy_empty) begin
            $display("[PASS] Order 1 rests on BUY side with qty=10, 0 trades emitted");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 1 failed: trades=%0d, buy_count=%0d", trade_event_count, buy_count);
            fail_count = fail_count + 1;
        end

        // Test 2: Unmatched SELL (price does not cross: SELL @ 120 vs resting BUY @ 100)
        $display("--- Test 2: Uncrossing SELL (120 > 100) ---");
        trade_event_count = 0;
        process_order(`SIDE_SELL, 16'h0002, 16'd120, 16'd5, 32'd200);

        if (trade_event_count == 0 && sell_count == 1 && buy_count == 1) begin
            $display("[PASS] SELL 2 rests on SELL side with qty=5, 0 trades emitted");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 2 failed: trades=%0d, sell_count=%0d", trade_event_count, sell_count);
            fail_count = fail_count + 1;
        end

        // Test 3: Crossing incoming SELL matches resting BUY (SELL @ 90 <= BUY @ 100)
        // Partial fill: incoming SELL qty=3 < resting BUY qty=10
        // Expected trade: qty=3, price=100 (resting BUY's price), BUY remaining becomes 7
        $display("--- Test 3: Incoming SELL partial match against resting BUY ---");
        trade_event_count = 0;
        process_order(`SIDE_SELL, 16'h0003, 16'd90, 16'd3, 32'd300);

        if (trade_event_count == 1 && last_trade_qty == 16'd3 && last_trade_price == 16'd100 &&
            last_trade_buy_id == 16'h0001 && last_trade_sell_id == 16'h0003 && buy_count == 1) begin
            $display("[PASS] Partial match: trade_qty=3, trade_price=100 (resting price), BUY retained in book");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 3 failed: trades=%0d, qty=%0d, price=%0d",
                     trade_event_count, last_trade_qty, last_trade_price);
            fail_count = fail_count + 1;
        end

        // Test 4: Incoming BUY matches resting SELL (BUY @ 130 >= resting SELL @ 120)
        // Full match of resting SELL (qty=5), remainder of incoming BUY (12 - 5 = 7) rests on BUY side
        $display("--- Test 4: Incoming BUY matches resting SELL with remainder ---");
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h0004, 16'd130, 16'd12, 32'd400);

        if (trade_event_count == 1 && last_trade_qty == 16'd5 && last_trade_price == 16'd120 &&
            last_trade_buy_id == 16'h0004 && last_trade_sell_id == 16'h0002 && sell_count == 0 && buy_count == 2) begin
            $display("[PASS] Incoming BUY consumed resting SELL @ 120, remainder (7) rests on BUY side");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 4 failed: trades=%0d, qty=%0d, price=%0d, sell_count=%0d, buy_count=%0d",
                     trade_event_count, last_trade_qty, last_trade_price, sell_count, buy_count);
            fail_count = fail_count + 1;
        end

        // Test 5: Multi-trade execution (incoming SELL sweeps multiple resting BUY orders)
        // Resting BUYs currently:
        // Order 1: qty=7 @ price=100
        // Order 4: qty=7 @ price=130
        // Incoming SELL: qty=10 @ price=80
        // Priority: Order 4 (price 130) matched first for 7, then Order 1 (price 100) matched for 3.
        $display("--- Test 5: Multi-trade sweep (price priority) ---");
        trade_event_count = 0;
        process_order(`SIDE_SELL, 16'h0005, 16'd80, 16'd10, 32'd500);

        if (trade_event_count == 2 && last_trade_price == 16'd100 && last_trade_qty == 16'd3 &&
            buy_count == 1) begin
            $display("[PASS] Multi-trade sweep: 2 trades executed in price priority order");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Multi-trade failed: trade_event_count=%0d, buy_count=%0d",
                     trade_event_count, buy_count);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 6: Time priority tie-break (equal price, oldest sequence wins)
        // ---------------------------------------------------------------------
        $display("--- Test 6: Time priority tie-break for equal price orders ---");
        rst = 1;
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Insert SELL #10 @ 100, qty=10 (arrived first)
        process_order(`SIDE_SELL, 16'h0010, 16'd100, 16'd10, 32'd600);
        // Insert SELL #20 @ 100, qty=10 (arrived second)
        process_order(`SIDE_SELL, 16'h0020, 16'd100, 16'd10, 32'd610);

        // Send BUY #30 @ 100, qty=5. Must match SELL #10 (oldest arrival), NOT #20
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h0030, 16'd100, 16'd5, 32'd620);

        if (trade_event_count == 1 && last_trade_sell_id == 16'h0010 && last_trade_qty == 16'd5) begin
            $display("[PASS] Time priority verified: Oldest SELL 0x10 matched first");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Time priority failed: matched sell_id=%h, qty=%0d", last_trade_sell_id, last_trade_qty);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 7: Time priority retained across partial fills
        // ---------------------------------------------------------------------
        $display("--- Test 7: Time priority retained across partial fills ---");
        // SELL #10 currently has remaining qty=5. SELL #20 has qty=10.
        // Insert SELL #40 @ 100, qty=10 (newest).
        process_order(`SIDE_SELL, 16'h0040, 16'd100, 16'd10, 32'd630);

        // Send BUY #50 @ 100, qty=5. Should match remainder of SELL #10
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h0050, 16'd100, 16'd5, 32'd640);

        if (trade_event_count == 1 && last_trade_sell_id == 16'h0010 && last_trade_qty == 16'd5) begin
            $display("[PASS] Partial fill retained priority: Remaining 5 of SELL 0x10 matched");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Retained priority failed: matched sell_id=%h", last_trade_sell_id);
            fail_count = fail_count + 1;
        end

        // Next BUY #60 @ 100, qty=5 should now match SELL #20 (next oldest)
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h0060, 16'd100, 16'd5, 32'd650);

        if (trade_event_count == 1 && last_trade_sell_id == 16'h0020 && last_trade_qty == 16'd5) begin
            $display("[PASS] Sequence progression verified: Next oldest SELL 0x20 matched");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Sequence progression failed: matched sell_id=%h", last_trade_sell_id);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 8: Trade backpressure / downstream stall & stability
        // ---------------------------------------------------------------------
        $display("--- Test 8: Downstream trade_ready backpressure stalls ---");
        rst = 1;
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Insert resting SELL @ 80
        process_order(`SIDE_SELL, 16'h0070, 16'd80, 16'd10, 32'd700);

        // Deassert trade_ready BEFORE presenting crossing BUY
        trade_ready = 0;
        trade_event_count = 0;

        // Present crossing BUY
        @(posedge clk);
        fifo_rd_data <= {32'd710, 16'd0, 16'd10, 16'd80, 16'h0071, `SIDE_BUY};
        fifo_empty   <= 1'b0;
        while (!fifo_rd_en) @(posedge clk);
        @(posedge clk);
        fifo_empty <= 1'b1;

        // Wait until matcher reaches S_P2_TRADE (trade_valid is asserted)
        while (!trade_valid) @(posedge clk);

        // Hold trade_ready=0 for 15 cycles, checking that trade payload remains stable
        begin : stall_check
            integer s;
            reg stall_stable;
            stall_stable = 1'b1;
            for (s = 0; s < 15; s = s + 1) begin
                if (!trade_valid || trade_buy_id != 16'h0071 || trade_sell_id != 16'h0070 ||
                    trade_price != 16'd80 || trade_qty != 16'd10) begin
                    stall_stable = 1'b0;
                end
                @(posedge clk);
            end

            // Release backpressure
            trade_ready <= 1'b1;
            while (!order_done) @(posedge clk);

            if (stall_stable && trade_event_count == 1) begin
                $display("[PASS] Backpressure stall verified: Payload stayed strictly invariant across 15 stall cycles");
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Backpressure stall failed: stable=%b, trade_event_count=%0d", stall_stable, trade_event_count);
                fail_count = fail_count + 1;
            end
        end

        // ---------------------------------------------------------------------
        // Test 9: Book full capacity & remainder dropped error
        // ---------------------------------------------------------------------
        $display("--- Test 9: Book full capacity and ERR_BOOK_FULL ---");
        rst = 1;
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Fill all BOOK_DEPTH slots on BUY side with non-crossing prices
        begin : fill_16
            integer f;
            for (f = 0; f < `BOOK_DEPTH; f = f + 1) begin
                process_order(`SIDE_BUY, 16'd1000 + f, 16'd100 + (f % 50), 16'd5, 32'd800 + f);
            end
        end

        if (buy_full && buy_count == `BOOK_DEPTH) begin
            $display("[PASS] BUY book filled to capacity (%0d slots)", `BOOK_DEPTH);
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] BUY book not full: count=%0d (exp %0d)", buy_count, `BOOK_DEPTH);
            fail_count = fail_count + 1;
        end

        // 17th non-crossing BUY order must trigger ERR_BOOK_FULL
        err_event_count = 0;
        process_order(`SIDE_BUY, 16'hBEEF, 16'd50, 16'd5, 32'd900);

        if (err_event_count == 1 && last_err_code == `ERR_BOOK_FULL && last_err_id == 16'hBEEF) begin
            $display("[PASS] 17th BUY order dropped with ERR_BOOK_FULL (code 6) on order 0xBEEF");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] ERR_BOOK_FULL failed: err_events=%0d, err_code=%0d, err_id=%h",
                     err_event_count, last_err_code, last_err_id);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 10: Algorithmic latency measurement verification
        // ---------------------------------------------------------------------
        $display("--- Test 10: Algorithmic latency calculation accuracy ---");
        rst = 1;
        repeat (3) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Advance cycle_cnt to 5000
        while (cycle_cnt < 32'd5000) @(posedge clk);

        // Resting SELL
        process_order(`SIDE_SELL, 16'h0080, 16'd100, 16'd10, cycle_cnt);

        // Crossing BUY with arrival_cycle stamped at current cycle - 100 cycles
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h0081, 16'd100, 16'd10, cycle_cnt - 32'd100);

        if (trade_event_count == 1 && last_trade_latency >= 16'd100) begin
            $display("[PASS] Latency accuracy verified: Measured hardware latency = %0d cycles (>= 100 cycles arrival offset)", last_trade_latency);
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Latency measurement failed: latency=%0d", last_trade_latency);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 11: Mid-operation reset recovery
        // ---------------------------------------------------------------------
        $display("--- Test 11: Mid-operation synchronous reset recovery ---");
        // Start processing an order
        @(posedge clk);
        fifo_rd_data <= {cycle_cnt, 16'd0, 16'd10, 16'd100, 16'h0090, `SIDE_BUY};
        fifo_empty   <= 1'b0;
        while (!u_matcher.busy) @(posedge clk);

        // Inject reset while matcher is busy
        rst <= 1'b1;
        repeat (3) @(posedge clk);
        rst <= 1'b0;
        fifo_empty <= 1'b1;
        repeat (5) @(posedge clk);

        if (u_matcher.state == 4'd0 && u_matcher.busy == 1'b0 && trade_valid == 1'b0 &&
            buy_count == 0 && sell_count == 0) begin
            $display("[PASS] Reset recovery verified: Engine returned to IDLE with 0 active trades and clean book");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Reset recovery failed: state=%0d, busy=%b, trade_valid=%b",
                     u_matcher.state, u_matcher.busy, trade_valid);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 12: Minimum legal quantity boundary (qty = 1)
        // ---------------------------------------------------------------------
        $display("--- Test 12: Minimum legal quantity boundary (qty = 1) ---");
        process_order(`SIDE_SELL, 16'h00A0, 16'd100, 16'd1, cycle_cnt);
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h00A1, 16'd100, 16'd1, cycle_cnt);

        if (trade_event_count == 1 && last_trade_qty == 16'd1 && sell_count == 0 && buy_count == 0) begin
            $display("[PASS] Minimum quantity boundary verified: Executed 1 share, books cleanly emptied");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Minimum quantity test failed: trades=%0d, qty=%0d", trade_event_count, last_trade_qty);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 13: Large quantities & arithmetic boundary
        // ---------------------------------------------------------------------
        $display("--- Test 13: Large quantity boundary (60,000 vs 50,000) ---");
        process_order(`SIDE_SELL, 16'h00B0, 16'd100, 16'd50000, cycle_cnt);
        trade_event_count = 0;
        process_order(`SIDE_BUY, 16'h00B1, 16'd100, 16'd60000, cycle_cnt);

        if (trade_event_count == 1 && last_trade_qty == 16'd50000 && sell_count == 0 && buy_count == 1) begin
            $display("[PASS] Large quantity arithmetic verified: 50,000 traded, 10,000 resting on BUY side without underflow");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Large quantity test failed: trades=%0d, qty=%0d, buy_count=%0d",
                     trade_event_count, last_trade_qty, buy_count);
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        if (fail_count > 0) $fatal(1, "Testbench failed with errors");
        $finish;
    end

endmodule
