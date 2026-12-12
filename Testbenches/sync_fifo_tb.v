`timescale 1ns/1ps

// =============================================================================
// File        : sync_fifo_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for sync_fifo with FWFT.
// =============================================================================

`include "me_defs.vh"

module sync_fifo_tb;

    localparam WIDTH  = 8;
    localparam DEPTH  = 4;
    localparam ADDR_W = 2;

    reg              clk;
    reg              rst;
    reg              wr_en;
    reg  [WIDTH-1:0] wr_data;
    wire             full;
    reg              rd_en;
    wire [WIDTH-1:0] rd_data;
    wire             empty;
    wire [ADDR_W:0]  count;
    wire             overflow;

    integer pass_count;
    integer fail_count;

    sync_fifo #(
        .WIDTH (WIDTH),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) dut (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (wr_en),
        .wr_data (wr_data),
        .full    (full),
        .rd_en   (rd_en),
        .rd_data (rd_data),
        .empty   (empty),
        .count   (count),
        .overflow(overflow)
    );

    always #5 clk = ~clk;

    initial begin
        $dumpfile("sim_sync_fifo.vcd");
        $dumpvars(0, sync_fifo_tb);

        clk        = 0;
        rst        = 1;
        wr_en      = 0;
        wr_data    = 8'h00;
        rd_en      = 0;
        pass_count = 0;
        fail_count = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge clk);

        $display("=== Starting sync_fifo Tests ===");

        // Test 1: Initial state check
        if (empty && !full && count == 0) begin
            $display("[PASS] Initial state empty=1, full=0, count=0");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Initial state incorrect: empty=%b, full=%b, count=%d", empty, full, count);
            fail_count = fail_count + 1;
        end

        // Test 2: Basic write and FWFT behavior
        wr_data <= 8'hAA;
        wr_en   <= 1'b1;
        @(posedge clk);
        wr_en   <= 1'b0;
        @(posedge clk);

        if (!empty && count == 1 && rd_data === 8'hAA) begin
            $display("[PASS] FWFT: rd_data is 0xAA immediately without asserting rd_en");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] FWFT failed: empty=%b, count=%d, rd_data=0x%02X", empty, count, rd_data);
            fail_count = fail_count + 1;
        end

        // Test 3: Read back the single entry
        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);

        if (empty && count == 0) begin
            $display("[PASS] FIFO emptied after reading head entry");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] FIFO not empty after read: empty=%b, count=%d", empty, count);
            fail_count = fail_count + 1;
        end

        // Test 4: Fill to full (4 entries: 0x11, 0x22, 0x33, 0x44)
        wr_en   <= 1'b1;
        wr_data <= 8'h11;
        @(posedge clk);
        wr_data <= 8'h22;
        @(posedge clk);
        wr_data <= 8'h33;
        @(posedge clk);
        wr_data <= 8'h44;
        @(posedge clk);
        wr_en   <= 1'b0;
        @(posedge clk);

        if (full && !empty && count == 4) begin
            $display("[PASS] FIFO full=1, count=4 after 4 writes");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] FIFO fill failed: full=%b, empty=%b, count=%d", full, empty, count);
            fail_count = fail_count + 1;
        end

        // Test 5: Write while full -> overflow pulse and ignored write
        wr_data <= 8'h55;
        wr_en   <= 1'b1;
        @(posedge clk);
        wr_en   <= 1'b0;
        #1;

        if (overflow && count == 4) begin
            $display("[PASS] Overflow pulse asserted on write when full, count remains 4");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Overflow check failed: overflow=%b, count=%d", overflow, count);
            fail_count = fail_count + 1;
        end
        @(posedge clk);

        // Test 6: Simultaneous read and write
        wr_data <= 8'h99;
        wr_en   <= 1'b1;
        rd_en   <= 1'b1;
        @(posedge clk);
        wr_en   <= 1'b0;
        rd_en   <= 1'b0;
        @(posedge clk);

        if (count == 4 && full) begin
            $display("[PASS] Simultaneous read+write kept count stable at 4");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Simultaneous read+write failed: count=%d, full=%b", count, full);
            fail_count = fail_count + 1;
        end

        // Drain all entries and verify FIFO ordering
        // Expected entries now: 0x22, 0x33, 0x44, 0x99
        if (rd_data === 8'h22) begin
            $display("[PASS] Head entry after first pop is 0x22");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Head entry expected 0x22, got 0x%02X", rd_data);
            fail_count = fail_count + 1;
        end

        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);
        if (rd_data === 8'h33) begin
            $display("[PASS] Second entry is 0x33");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Second entry expected 0x33, got 0x%02X", rd_data);
            fail_count = fail_count + 1;
        end

        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);
        if (rd_data === 8'h44) begin
            $display("[PASS] Third entry is 0x44");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Third entry expected 0x44, got 0x%02X", rd_data);
            fail_count = fail_count + 1;
        end

        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);
        if (rd_data === 8'h99) begin
            $display("[PASS] Fourth entry is 0x99");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Fourth entry expected 0x99, got 0x%02X", rd_data);
            fail_count = fail_count + 1;
        end

        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);

        // Test 7: Read while empty
        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);
        if (empty && count == 0) begin
            $display("[PASS] Read while empty handled gracefully; count=0");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Read while empty caused invalid state: empty=%b, count=%d", empty, count);
            fail_count = fail_count + 1;
        end

        // Test 8: Reset mid-operation
        wr_data <= 8'h77;
        wr_en   <= 1'b1;
        @(posedge clk);
        wr_data <= 8'h88;
        @(posedge clk);
        wr_en   <= 1'b0;
        @(posedge clk);

        rst <= 1'b1;
        @(posedge clk);
        rst <= 1'b0;
        @(posedge clk);

        if (empty && !full && count == 0) begin
            $display("[PASS] Reset cleared FIFO to empty=1, count=0");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Reset mid-operation failed: empty=%b, count=%d", empty, count);
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
