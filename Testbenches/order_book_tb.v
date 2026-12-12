`timescale 1ns/1ps

// =============================================================================
// File        : order_book_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for order_book.
// =============================================================================

`include "me_defs.vh"

module order_book_tb;

    reg                  clk;
    reg                  rst;

    reg                  cmd_valid;
    wire                 cmd_ready;
    reg  [1:0]           cmd_op;
    reg                  cmd_side;
    reg  [`BIDX_W-1:0]   cmd_idx;
    reg  [`ID_W-1:0]     cmd_id;
    reg  [`PRICE_W-1:0]  cmd_price;
    reg  [`QTY_W-1:0]    cmd_qty;

    wire                 rsp_valid;
    wire                 rsp_found;
    wire                 rsp_full;
    wire [`BIDX_W-1:0]   rsp_idx;
    wire [`ID_W-1:0]     rsp_id;
    wire [`PRICE_W-1:0]  rsp_price;
    wire [`QTY_W-1:0]    rsp_qty;

    wire [`BIDX_W:0]     buy_count;
    wire [`BIDX_W:0]     sell_count;
    wire                 buy_empty;
    wire                 sell_empty;
    wire                 buy_full;
    wire                 sell_full;

    integer pass_count;
    integer fail_count;

    order_book dut (
        .clk       (clk),
        .rst       (rst),
        .cmd_valid (cmd_valid),
        .cmd_ready (cmd_ready),
        .cmd_op    (cmd_op),
        .cmd_side  (cmd_side),
        .cmd_idx   (cmd_idx),
        .cmd_id    (cmd_id),
        .cmd_price (cmd_price),
        .cmd_qty   (cmd_qty),
        .rsp_valid (rsp_valid),
        .rsp_found (rsp_found),
        .rsp_full  (rsp_full),
        .rsp_idx   (rsp_idx),
        .rsp_id    (rsp_id),
        .rsp_price (rsp_price),
        .rsp_qty   (rsp_qty),
        .buy_count (buy_count),
        .sell_count(sell_count),
        .buy_empty (buy_empty),
        .sell_empty(sell_empty),
        .buy_full  (buy_full),
        .sell_full (sell_full)
    );

    always #5 clk = ~clk;

    // Command issue task
    task send_cmd(
        input [1:0]           op,
        input                 side,
        input [`BIDX_W-1:0]   idx,
        input [`ID_W-1:0]     id,
        input [`PRICE_W-1:0]  price,
        input [`QTY_W-1:0]    qty
    );
        integer timeout;
        begin
            @(posedge clk);
            while (!cmd_ready) @(posedge clk);

            cmd_op    <= op;
            cmd_side  <= side;
            cmd_idx   <= idx;
            cmd_id    <= id;
            cmd_price <= price;
            cmd_qty   <= qty;
            cmd_valid <= 1'b1;
            @(posedge clk);
            cmd_valid <= 1'b0;

            timeout = 100;
            while (!rsp_valid && timeout > 0) begin
                @(posedge clk);
                timeout = timeout - 1;
            end
            if (timeout == 0) begin
                $display("[FAIL] Command timed out waiting for rsp_valid");
                fail_count = fail_count + 1;
            end
        end
    endtask

    reg [`BIDX_W-1:0] saved_idx;

    initial begin
        $dumpfile("sim_order_book.vcd");
        $dumpvars(0, order_book_tb);

        clk        = 0;
        rst        = 1;
        cmd_valid  = 0;
        cmd_op     = 0;
        cmd_side   = 0;
        cmd_idx    = 0;
        cmd_id     = 0;
        cmd_price  = 0;
        cmd_qty    = 0;
        pass_count = 0;
        fail_count = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        $display("=== Starting order_book Tests ===");

        // Test 1: Empty book check
        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (!rsp_found && buy_empty) begin
            $display("[PASS] Empty book returns rsp_found=0 and buy_empty=1");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Empty book check failed: found=%b, empty=%b", rsp_found, buy_empty);
            fail_count = fail_count + 1;
        end

        // Test 2: Insert single BUY order
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0001, 16'd100, 16'd10);
        if (!rsp_full && buy_count == 1) begin
            $display("[PASS] Inserted BUY order {id=1, price=100, qty=10}, buy_count=1");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Insert BUY failed: full=%b, count=%d", rsp_full, buy_count);
            fail_count = fail_count + 1;
        end

        // Find best BUY
        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0001 && rsp_price == 16'd100 && rsp_qty == 16'd10) begin
            $display("[PASS] FIND_BEST BUY found order 1 @ 100");
            pass_count = pass_count + 1;
            saved_idx = rsp_idx;
        end else begin
            $display("[FAIL] FIND_BEST BUY failed");
            fail_count = fail_count + 1;
        end

        // Test 3: Price priority (insert order with higher price 120)
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0002, 16'd120, 16'd5);
        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0002 && rsp_price == 16'd120) begin
            $display("[PASS] Price priority: highest price 120 selected over 100");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Price priority failed: best id=%d, price=%d", rsp_id, rsp_price);
            fail_count = fail_count + 1;
        end

        // Test 4: Time priority for equal prices (reset and insert two orders with price=100)
        rst = 1;
        @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0010, 16'd100, 16'd5);
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0020, 16'd100, 16'd8);
        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0010) begin
            $display("[PASS] Time priority: earliest sequence order 0x10 selected for equal price 100");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Time priority failed: got id=%h", rsp_id);
            fail_count = fail_count + 1;
        end

        // Test 5: SELL side price priority (lowest price wins)
        send_cmd(`OP_INSERT, `SIDE_SELL, 0, 16'h0030, 16'd90, 16'd10);
        send_cmd(`OP_INSERT, `SIDE_SELL, 0, 16'h0040, 16'd80, 16'd15);
        send_cmd(`OP_FIND_BEST, `SIDE_SELL, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0040 && rsp_price == 16'd80) begin
            $display("[PASS] SELL price priority: lowest price 80 selected over 90");
            pass_count = pass_count + 1;
            saved_idx = rsp_idx;
        end else begin
            $display("[FAIL] SELL price priority failed: best id=%h, price=%d", rsp_id, rsp_price);
            fail_count = fail_count + 1;
        end

        // Test 6: UPDATE qty > 0
        send_cmd(`OP_UPDATE, `SIDE_SELL, saved_idx, 0, 0, 16'd7);
        send_cmd(`OP_FIND_BEST, `SIDE_SELL, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0040 && rsp_qty == 16'd7) begin
            $display("[PASS] OP_UPDATE reduced quantity to 7");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] OP_UPDATE qty failed: qty=%d", rsp_qty);
            fail_count = fail_count + 1;
        end

        // Test 7: UPDATE qty == 0 frees slot
        send_cmd(`OP_UPDATE, `SIDE_SELL, saved_idx, 0, 0, 16'd0);
        send_cmd(`OP_FIND_BEST, `SIDE_SELL, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0030) begin
            $display("[PASS] OP_UPDATE with qty=0 freed slot, next best order 0x30 selected");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] OP_UPDATE qty=0 failed to free slot");
            fail_count = fail_count + 1;
        end

        // Test 8: Book full condition
        rst = 1;
        @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Fill all 16 slots of BUY side
        begin : fill_loop
            integer j;
            for (j = 0; j < `BOOK_DEPTH; j = j + 1) begin
                send_cmd(`OP_INSERT, `SIDE_BUY, 0, j + 1, 16'd100 + j, 16'd5);
            end
        end

        if (buy_full && buy_count == `BOOK_DEPTH) begin
            $display("[PASS] Book correctly indicates buy_full=1 after %0d inserts", `BOOK_DEPTH);
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] buy_full flag failed: full=%b, count=%d", buy_full, buy_count);
            fail_count = fail_count + 1;
        end

        // 17th insert must result in rsp_full=1
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h9999, 16'd200, 16'd5);
        if (rsp_full) begin
            $display("[PASS] 17th INSERT rejected with rsp_full=1");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] 17th INSERT did not return rsp_full");
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 9: Physical slot index independence
        // ---------------------------------------------------------------------
        $display("--- Test 9: Physical slot index independence ---");
        rst = 1;
        @(posedge clk);
        rst = 0;
        repeat (2) @(posedge clk);

        // Insert lower price order first into slot 0
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0001, 16'd50, 16'd10);
        // Insert highest price order second into slot 1
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0002, 16'd250, 16'd10);
        // Insert medium price order third into slot 2
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0003, 16'd150, 16'd10);

        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0002 && rsp_price == 16'd250 && rsp_idx == 1) begin
            $display("[PASS] Slot independence: Highest price 250 in slot 1 selected over slot 0 (50)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Slot independence failed: best id=%h, price=%0d, idx=%0d", rsp_id, rsp_price, rsp_idx);
            fail_count = fail_count + 1;
        end

        // ---------------------------------------------------------------------
        // Test 10: Slot compaction, sparsity and reuse
        // ---------------------------------------------------------------------
        $display("--- Test 10: Slot sparsity, deletion and reuse ---");
        // Free slot 1 (order 0x0002 @ 250)
        send_cmd(`OP_UPDATE, `SIDE_BUY, 1, 0, 0, 16'd0);
        if (buy_count == 2) begin
            $display("[PASS] Slot 1 freed, buy_count decremented from 3 to 2");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Slot 1 delete failed: buy_count=%0d", buy_count);
            fail_count = fail_count + 1;
        end

        // Best should now be slot 2 (price 150)
        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0003 && rsp_price == 16'd150) begin
            $display("[PASS] Next best order (0x0003 @ 150) selected after deleting 250");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Selection after delete failed: id=%h, price=%0d", rsp_id, rsp_price);
            fail_count = fail_count + 1;
        end

        // Insert new order 0x0004 @ 300 -> should reuse the freed slot 1
        send_cmd(`OP_INSERT, `SIDE_BUY, 0, 16'h0004, 16'd300, 16'd8);
        send_cmd(`OP_FIND_BEST, `SIDE_BUY, 0, 0, 0, 0);
        if (rsp_found && rsp_id == 16'h0004 && rsp_price == 16'd300 && rsp_idx == 1 && buy_count == 3) begin
            $display("[PASS] Freed slot 1 cleanly reused by new order 0x0004 @ 300, count restored to 3");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Slot reuse failed: id=%h, idx=%0d, count=%0d", rsp_id, rsp_idx, buy_count);
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        if (fail_count > 0) $fatal(1, "Testbench failed with errors");
        $finish;
    end

endmodule
