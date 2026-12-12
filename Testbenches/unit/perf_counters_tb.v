`timescale 1ns/1ps

// =============================================================================
// File        : perf_counters_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for perf_counters.
// =============================================================================

`include "me_defs.vh"

module perf_counters_tb;

    reg              clk;
    reg              rst;
    reg              rx_valid;
    reg              order_accepted;
    reg              order_done;
    reg              trade_accepted;
    reg              snapshot;
    reg  [`CYC_W-1:0] trade_latency_in;
    reg              trade_lat_valid;

    wire [`CYC_W-1:0] cycle_cnt;
    wire [31:0]       snap_orders;
    wire [31:0]       snap_trades;
    wire [31:0]       snap_active;
    wire [31:0]       live_orders;
    wire [31:0]       live_trades;
    wire [31:0]       max_latency;
    wire [31:0]       total_latency;

    integer pass_count;
    integer fail_count;

    reg  [15:0]      fifo_count;
    reg              fifo_overflow;
    reg              dropped_err_pulse;
    reg              clear_counters;

    wire [15:0]      snap_min_latency;
    wire [15:0]      snap_max_latency;
    wire [31:0]      snap_sum_latency;
    wire [15:0]      snap_fifo_hwm;
    wire [15:0]      snap_overflow_cnt;
    wire [15:0]      snap_dropped_errors;

    perf_counters dut (
        .clk                (clk),
        .rst                (rst),
        .rx_valid           (rx_valid),
        .order_accepted     (order_accepted),
        .order_done         (order_done),
        .trade_accepted     (trade_accepted),
        .snapshot           (snapshot),
        .trade_latency_in   (trade_latency_in),
        .trade_lat_valid    (trade_lat_valid),
        .fifo_count         (fifo_count),
        .fifo_overflow      (fifo_overflow),
        .dropped_err_pulse  (dropped_err_pulse),
        .clear_counters     (clear_counters),
        .cycle_cnt          (cycle_cnt),
        .snap_orders        (snap_orders),
        .snap_trades        (snap_trades),
        .snap_active        (snap_active),
        .snap_min_latency   (snap_min_latency),
        .snap_max_latency   (snap_max_latency),
        .snap_sum_latency   (snap_sum_latency),
        .snap_fifo_hwm      (snap_fifo_hwm),
        .snap_overflow_cnt  (snap_overflow_cnt),
        .snap_dropped_errors(snap_dropped_errors),
        .live_orders        (live_orders),
        .live_trades        (live_trades),
        .max_latency        (max_latency),
        .total_latency      (total_latency)
    );

    always #5 clk = ~clk;

    initial begin
        $dumpfile("sim_perf_counters.vcd");
        $dumpvars(0, perf_counters_tb);

        clk              = 0;
        rst              = 1;
        rx_valid         = 0;
        order_accepted   = 0;
        order_done       = 0;
        trade_accepted   = 0;
        snapshot         = 0;
        trade_latency_in = 0;
        trade_lat_valid  = 0;
        fifo_count       = 0;
        fifo_overflow    = 0;
        dropped_err_pulse= 0;
        clear_counters   = 0;
        pass_count       = 0;
        fail_count       = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge clk);

        $display("=== Starting perf_counters Tests ===");

        // Test 1: cycle_cnt increments
        if (cycle_cnt > 0) begin
            $display("[PASS] cycle_cnt is incrementing: %0d", cycle_cnt);
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] cycle_cnt is not incrementing: %0d", cycle_cnt);
            fail_count = fail_count + 1;
        end

        // Test 2: orders_processed increments
        repeat (3) begin
            order_done <= 1'b1;
            @(posedge clk);
            order_done <= 1'b0;
            @(posedge clk);
        end
        if (live_orders == 3) begin
            $display("[PASS] live_orders correctly counted 3 orders");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] live_orders expected 3, got %0d", live_orders);
            fail_count = fail_count + 1;
        end

        // Test 3: trades_executed increments
        repeat (5) begin
            trade_accepted <= 1'b1;
            @(posedge clk);
            trade_accepted <= 1'b0;
            @(posedge clk);
        end
        if (live_trades == 5) begin
            $display("[PASS] live_trades correctly counted 5 trades");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] live_trades expected 5, got %0d", live_trades);
            fail_count = fail_count + 1;
        end

        // Test 4: active_cycles counter starts
        order_accepted <= 1'b1;
        @(posedge clk);
        order_accepted <= 1'b0;
        repeat (20) @(posedge clk);

        // Snapshot
        snapshot <= 1'b1;
        @(posedge clk);
        snapshot <= 1'b0;
        @(posedge clk);

        if (snap_orders == 3 && snap_trades == 5 && snap_active >= 20) begin
            $display("[PASS] Snapshot latched orders=3, trades=5, active=%0d", snap_active);
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Snapshot latch failed: orders=%0d, trades=%0d, active=%0d", snap_orders, snap_trades, snap_active);
            fail_count = fail_count + 1;
        end

        // Test 5: Snapshot stability
        repeat (4) begin
            order_done <= 1'b1;
            @(posedge clk);
            order_done <= 1'b0;
            @(posedge clk);
        end
        if (snap_orders == 3 && live_orders == 7) begin
            $display("[PASS] snap_orders remained stable (3) while live_orders advanced to 7");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Snapshot stability failed: snap=%0d, live=%0d", snap_orders, live_orders);
            fail_count = fail_count + 1;
        end

        // Test 6: Latency tracking (max and total)
        trade_latency_in <= 32'd500;
        trade_lat_valid  <= 1'b1;
        @(posedge clk);
        trade_latency_in <= 32'd200;
        @(posedge clk);
        trade_lat_valid  <= 1'b0;
        @(posedge clk);

        if (max_latency == 32'd500 && total_latency == 32'd700) begin
            $display("[PASS] Latency statistics correct: max=%0d, total=%0d", max_latency, total_latency);
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Latency statistics incorrect: max=%0d, total=%0d", max_latency, total_latency);
            fail_count = fail_count + 1;
        end

        // Test 7: Reset behavior
        rst <= 1'b1;
        @(posedge clk);
        rst <= 1'b0;
        @(posedge clk);

        if (live_orders == 0 && live_trades == 0 && max_latency == 0 && snap_orders == 0) begin
            $display("[PASS] Reset cleared all counters");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Reset did not clear all counters");
            fail_count = fail_count + 1;
        end

        // Test 8: rx_valid strictly resets cycle_cnt (latency counter)
        repeat (10) @(posedge clk);
        if (cycle_cnt >= 10) begin
            rx_valid <= 1'b1;
            @(posedge clk);
            rx_valid <= 1'b0;
            @(posedge clk);
            if (cycle_cnt <= 2) begin
                $display("[PASS] rx_valid strictly reset latency counter cycle_cnt (now %0d)", cycle_cnt);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] rx_valid failed to reset cycle_cnt (got %0d)", cycle_cnt);
                fail_count = fail_count + 1;
            end
        end else begin
            $display("[FAIL] cycle_cnt did not advance before rx_valid test");
            fail_count = fail_count + 1;
        end

        // Test 9: Extended performance statistics & snapshot
        fifo_count <= 16'd15;
        fifo_overflow <= 1'b1;
        dropped_err_pulse <= 1'b1;
        @(posedge clk);
        fifo_overflow <= 1'b0;
        dropped_err_pulse <= 1'b0;
        snapshot <= 1'b1;
        @(posedge clk);
        snapshot <= 1'b0;
        @(posedge clk);

        if (snap_fifo_hwm == 16'd15 && snap_overflow_cnt == 16'd1 && snap_dropped_errors == 16'd1) begin
            $display("[PASS] Extended counters snapped correctly (HWM=15, Overflow=1, Dropped=1)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Extended counters snapshot failed: HWM=%d Ovf=%d Drop=%d",
                     snap_fifo_hwm, snap_overflow_cnt, snap_dropped_errors);
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
