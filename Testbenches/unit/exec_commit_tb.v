`timescale 1ns/1ps

// =============================================================================
// File        : exec_commit_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for exec_commit execution datapath.
// =============================================================================

`include "me_defs.vh"

module exec_commit_tb;

    reg                  clk;
    reg                  rst;
    reg                  start;
    reg                  inc_side;
    reg  [`ID_W-1:0]     inc_id;
    reg  [`QTY_W-1:0]    inc_remaining;
    reg  [`BIDX_W-1:0]   res_idx;
    reg  [`ID_W-1:0]     res_id;
    reg  [`PRICE_W-1:0]  res_price;
    reg  [`QTY_W-1:0]    res_qty;

    wire                 done;
    wire [`QTY_W-1:0]    trade_qty;
    wire [`QTY_W-1:0]    new_inc_remaining;
    wire [`QTY_W-1:0]    new_res_qty;
    wire [`ID_W-1:0]     trade_buy_id;
    wire [`ID_W-1:0]     trade_sell_id;
    wire [`PRICE_W-1:0]  trade_price;
    wire [`BIDX_W-1:0]   upd_idx;
    wire [`QTY_W-1:0]    upd_qty;

    integer pass_count;
    integer fail_count;

    exec_commit dut (
        .clk              (clk),
        .rst              (rst),
        .start            (start),
        .inc_side         (inc_side),
        .inc_id           (inc_id),
        .inc_remaining    (inc_remaining),
        .res_idx          (res_idx),
        .res_id           (res_id),
        .res_price        (res_price),
        .res_qty          (res_qty),
        .done             (done),
        .trade_qty        (trade_qty),
        .new_inc_remaining(new_inc_remaining),
        .new_res_qty      (new_res_qty),
        .trade_buy_id     (trade_buy_id),
        .trade_sell_id    (trade_sell_id),
        .trade_price      (trade_price),
        .upd_idx          (upd_idx),
        .upd_qty          (upd_qty)
    );

    always #5 clk = ~clk;

    initial begin
        $dumpfile("sim_exec_commit.vcd");
        $dumpvars(0, exec_commit_tb);

        clk           = 0;
        rst           = 1;
        start         = 0;
        inc_side      = `SIDE_BUY;
        inc_id        = 16'h0001;
        inc_remaining = 16'd20;
        res_idx       = 4'd2;
        res_id        = 16'h0002;
        res_price     = 16'd100;
        res_qty       = 16'd10;
        pass_count    = 0;
        fail_count    = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge clk);

        $display("=== Starting exec_commit Tests ===");

        // Test 1: inc_remaining > res_qty (incoming BUY partially fills resting SELL)
        start <= 1'b1;
        @(posedge clk);
        start <= 1'b0;
        @(posedge clk);

        // Check 1-cycle latency timing: done must be 1 on this cycle
        if (done) begin
            $display("[PASS] Done asserted exactly 1 cycle after start");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Done not asserted 1 cycle after start");
            fail_count = fail_count + 1;
        end

        if (trade_qty == 16'd10 && new_inc_remaining == 16'd10 && new_res_qty == 16'd0 &&
            trade_buy_id == 16'h0001 && trade_sell_id == 16'h0002 &&
            trade_price == 16'd100 && upd_idx == 4'd2 && upd_qty == 16'd0) begin
            $display("[PASS] Test 1: inc_remaining > res_qty calculated correctly");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 1 failed: trade_qty=%d, inc_rem=%d, res_rem=%d", trade_qty, new_inc_remaining, new_res_qty);
            fail_count = fail_count + 1;
        end
        @(posedge clk);

        // Test 2: inc_remaining < res_qty (incoming SELL completely filled by resting BUY)
        inc_side      <= `SIDE_SELL;
        inc_id        <= 16'h0003;
        inc_remaining <= 16'd5;
        res_idx       <= 4'd1;
        res_id        <= 16'h0004;
        res_price     <= 16'd120;
        res_qty       <= 16'd15;
        start         <= 1'b1;
        @(posedge clk);
        start         <= 1'b0;
        @(posedge clk);

        if (trade_qty == 16'd5 && new_inc_remaining == 16'd0 && new_res_qty == 16'd10 &&
            trade_buy_id == 16'h0004 && trade_sell_id == 16'h0003 &&
            trade_price == 16'd120 && upd_idx == 4'd1 && upd_qty == 16'd10) begin
            $display("[PASS] Test 2: inc_remaining < res_qty (SELL incoming) correct");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 2 failed: trade_qty=%d, inc_rem=%d, res_rem=%d", trade_qty, new_inc_remaining, new_res_qty);
            fail_count = fail_count + 1;
        end
        @(posedge clk);

        // Test 3: Exact match (both quantities equal)
        inc_side      <= `SIDE_BUY;
        inc_id        <= 16'h0005;
        inc_remaining <= 16'd10;
        res_idx       <= 4'd0;
        res_id        <= 16'h0006;
        res_price     <= 16'd80;
        res_qty       <= 16'd10;
        start         <= 1'b1;
        @(posedge clk);
        start         <= 1'b0;
        @(posedge clk);

        if (trade_qty == 16'd10 && new_inc_remaining == 16'd0 && new_res_qty == 16'd0) begin
            $display("[PASS] Test 3: Exact fill leaves 0 remaining on both sides");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Test 3 exact fill failed");
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
