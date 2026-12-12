`timescale 1ns/1ps

// =============================================================================
// File        : trade_output_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for trade_output packet serialisation.
// =============================================================================

`include "me_defs.vh"

module trade_output_tb;

    reg              clk;
    reg              rst;

    reg              trade_valid;
    wire             trade_ready;
    reg  [`ID_W-1:0]  trade_buy_id;
    reg  [`ID_W-1:0]  trade_sell_id;
    reg  [`PRICE_W-1:0] trade_price;
    reg  [`QTY_W-1:0] trade_qty;
    reg  [15:0]       trade_latency;

    reg              err_valid;
    reg  [3:0]        err_code;
    reg  [`ID_W-1:0]  err_id;

    reg              stats_req;
    reg  [31:0]       snap_orders;
    reg  [31:0]       snap_trades;
    reg  [31:0]       snap_active;
    reg  [15:0]       snap_min_latency;
    reg  [15:0]       snap_max_latency;
    reg  [31:0]       snap_sum_latency;
    reg  [15:0]       snap_fifo_hwm;
    reg  [15:0]       snap_overflow_cnt;
    reg  [15:0]       snap_dropped_errors;
    reg               bench_running;
    wire              dropped_err_pulse;

    wire             tx_valid;
    wire [7:0]        tx_data;
    reg              tx_ready;

    integer pass_count;
    integer fail_count;

    trade_output dut (
        .clk                (clk),
        .rst                (rst),
        .trade_valid        (trade_valid),
        .trade_ready        (trade_ready),
        .trade_buy_id       (trade_buy_id),
        .trade_sell_id      (trade_sell_id),
        .trade_price        (trade_price),
        .trade_qty          (trade_qty),
        .trade_latency      (trade_latency),
        .err_valid          (err_valid),
        .err_code           (err_code),
        .err_id             (err_id),
        .dropped_err_pulse  (dropped_err_pulse),
        .stats_req          (stats_req),
        .snap_orders        (snap_orders),
        .snap_trades        (snap_trades),
        .snap_active        (snap_active),
        .snap_min_latency   (snap_min_latency),
        .snap_max_latency   (snap_max_latency),
        .snap_sum_latency   (snap_sum_latency),
        .snap_fifo_hwm      (snap_fifo_hwm),
        .snap_overflow_cnt  (snap_overflow_cnt),
        .snap_dropped_errors(snap_dropped_errors),
        .bench_running      (bench_running),
        .tx_valid           (tx_valid),
        .tx_data            (tx_data),
        .tx_ready           (tx_ready)
    );

    always #5 clk = ~clk;

    // Byte collector buffer
    reg [7:0] rx_buffer [0:31];
    integer   rx_count;

    task collect_packet(input integer num_bytes);
        integer timeout;
        begin
            rx_count = 0;
            timeout = 500;
            while (rx_count < num_bytes && timeout > 0) begin
                @(posedge clk);
                if (tx_valid) begin
                    tx_ready <= 1'b1;
                    rx_buffer[rx_count] = tx_data;
                    rx_count = rx_count + 1;
                    @(posedge clk);
                    tx_ready <= 1'b0;
                end
                timeout = timeout - 1;
            end
            if (timeout == 0) begin
                $display("[FAIL] Timeout collecting packet (got %0d/%0d bytes)", rx_count, num_bytes);
                fail_count = fail_count + 1;
            end
        end
    endtask

    initial begin
        $dumpfile("sim_trade_output.vcd");
        $dumpvars(0, trade_output_tb);

        clk           = 0;
        rst           = 1;
        trade_valid   = 0;
        trade_buy_id  = 0;
        trade_sell_id = 0;
        trade_price   = 0;
        trade_qty     = 0;
        trade_latency = 0;
        err_valid     = 0;
        err_code      = 0;
        err_id        = 0;
        stats_req     = 0;
        snap_orders   = 0;
        snap_trades   = 0;
        snap_active   = 0;
        snap_min_latency    = 0;
        snap_max_latency    = 0;
        snap_sum_latency    = 0;
        snap_fifo_hwm       = 0;
        snap_overflow_cnt   = 0;
        snap_dropped_errors = 0;
        bench_running       = 0;
        tx_ready      = 0;
        pass_count    = 0;
        fail_count    = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge clk);

        $display("=== Starting trade_output Tests ===");

        // Test 1: Single TRADE packet serialisation (12 bytes total: header + 10 payload + checksum)
        @(posedge clk);
        trade_buy_id  <= 16'h0001;
        trade_sell_id <= 16'h0002;
        trade_price   <= 16'd100;
        trade_qty     <= 16'd10;
        trade_latency <= 16'd500;
        trade_valid   <= 1'b1;
        @(posedge clk);
        trade_valid   <= 1'b0;

        collect_packet(12);

        begin : check_trade
            reg [7:0] exp_chk;
            integer i;
            exp_chk = 8'd0;
            for (i = 1; i <= 10; i = i + 1) begin
                exp_chk = exp_chk ^ rx_buffer[i];
            end

            if (rx_buffer[0] == `PKT_HEADER_TRADE &&
                {rx_buffer[1], rx_buffer[2]} == 16'h0001 &&
                {rx_buffer[3], rx_buffer[4]} == 16'h0002 &&
                {rx_buffer[5], rx_buffer[6]} == 16'd100  &&
                {rx_buffer[7], rx_buffer[8]} == 16'd10   &&
                {rx_buffer[9], rx_buffer[10]} == 16'd500 &&
                rx_buffer[11] == exp_chk) begin
                $display("[PASS] TRADE packet fields and checksum 0x%02X verified", exp_chk);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] TRADE packet mismatch: header=0x%02X, chk=0x%02X (exp 0x%02X)",
                         rx_buffer[0], rx_buffer[11], exp_chk);
                fail_count = fail_count + 1;
            end
        end
        repeat (5) @(posedge clk);

        // Test 2: ERROR packet serialisation (5 bytes)
        err_code  <= `ERR_BAD_CHECKSUM;
        err_id    <= 16'hABCD;
        err_valid <= 1'b1;
        @(posedge clk);
        err_valid <= 1'b0;

        collect_packet(5);

        begin : check_err
            reg [7:0] exp_chk;
            exp_chk = rx_buffer[1] ^ rx_buffer[2] ^ rx_buffer[3];
            if (rx_buffer[0] == `PKT_HEADER_ERR &&
                rx_buffer[1] == 8'd1 &&
                {rx_buffer[2], rx_buffer[3]} == 16'hABCD &&
                rx_buffer[4] == exp_chk) begin
                $display("[PASS] ERROR packet fields and checksum 0x%02X verified", exp_chk);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] ERROR packet mismatch: header=0x%02X, code=%d, chk=0x%02X (exp 0x%02X)",
                         rx_buffer[0], rx_buffer[1], rx_buffer[4], exp_chk);
                fail_count = fail_count + 1;
            end
        end
        repeat (5) @(posedge clk);

        // Test 3: STATS packet serialisation (14 bytes) + STATS_EXT (16 bytes)
        snap_orders         <= 32'd42;
        snap_trades         <= 32'd15;
        snap_active         <= 32'd12345;
        snap_min_latency    <= 16'd10;
        snap_max_latency    <= 16'd50;
        snap_sum_latency    <= 32'd1000;
        snap_fifo_hwm       <= 16'd8;
        snap_overflow_cnt   <= 16'd0;
        snap_dropped_errors <= 16'd0;
        bench_running       <= 1'b0;
        stats_req           <= 1'b1;
        @(posedge clk);
        stats_req           <= 1'b0;

        collect_packet(14);

        begin : check_stats
            reg [7:0] exp_chk;
            integer k;
            exp_chk = 8'd0;
            for (k = 1; k <= 12; k = k + 1) begin
                exp_chk = exp_chk ^ rx_buffer[k];
            end

            if (rx_buffer[0] == `PKT_HEADER_STATS &&
                {rx_buffer[1], rx_buffer[2], rx_buffer[3], rx_buffer[4]} == 32'd42 &&
                {rx_buffer[5], rx_buffer[6], rx_buffer[7], rx_buffer[8]} == 32'd15 &&
                {rx_buffer[9], rx_buffer[10], rx_buffer[11], rx_buffer[12]} == 32'd12345 &&
                rx_buffer[13] == exp_chk) begin
                $display("[PASS] STATS packet fields and checksum 0x%02X verified", exp_chk);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] STATS packet mismatch");
                fail_count = fail_count + 1;
            end
        end

        // Immediately collect STATS_EXT (16 bytes)
        collect_packet(16);
        begin : check_stats_ext
            reg [7:0] exp_chk_ext;
            integer m;
            exp_chk_ext = 8'd0;
            for (m = 1; m <= 14; m = m + 1) begin
                exp_chk_ext = exp_chk_ext ^ rx_buffer[m];
            end

            if (rx_buffer[0] == `PKT_HEADER_STATS_EXT &&
                {rx_buffer[1], rx_buffer[2]} == 16'd10 &&
                {rx_buffer[3], rx_buffer[4]} == 16'd50 &&
                {rx_buffer[5], rx_buffer[6], rx_buffer[7], rx_buffer[8]} == 32'd1000 &&
                {rx_buffer[9], rx_buffer[10]} == 16'd8 &&
                rx_buffer[15] == exp_chk_ext) begin
                $display("[PASS] STATS_EXT packet fields and checksum 0x%02X verified", exp_chk_ext);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] STATS_EXT packet mismatch: header=0x%02X chk=0x%02X exp=0x%02X",
                         rx_buffer[0], rx_buffer[15], exp_chk_ext);
                fail_count = fail_count + 1;
            end
        end
        repeat (5) @(posedge clk);

        // Test 4: Priority TRADE > ERROR
        trade_buy_id  <= 16'h0010;
        trade_sell_id <= 16'h0020;
        trade_price   <= 16'd50;
        trade_qty     <= 16'd2;
        trade_latency <= 16'd100;
        trade_valid   <= 1'b1;
        err_code      <= `ERR_INVALID_TYPE;
        err_id        <= 16'h0010;
        err_valid     <= 1'b1;
        @(posedge clk);
        trade_valid   <= 1'b0;
        err_valid     <= 1'b0;

        // First packet must be TRADE (header 0x55)
        collect_packet(12);
        if (rx_buffer[0] == `PKT_HEADER_TRADE) begin
            $display("[PASS] Priority: TRADE packet transmitted before ERROR");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Priority failed: expected TRADE (0x55), got 0x%02X", rx_buffer[0]);
            fail_count = fail_count + 1;
        end

        // Second packet must be ERROR (header 0xEE)
        collect_packet(5);
        if (rx_buffer[0] == `PKT_HEADER_ERR) begin
            $display("[PASS] Buffered ERROR packet transmitted next");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Buffered ERROR failed: expected 0xEE, got 0x%02X", rx_buffer[0]);
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
