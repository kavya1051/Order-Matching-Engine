`timescale 1ns/1ps

// =============================================================================
// File        : order_parser_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for order_parser.
// =============================================================================

`include "me_defs.vh"

module order_parser_tb;

    reg              clk;
    reg              rst;
    reg              byte_valid;
    reg  [7:0]       byte_data;
    reg  [`CYC_W-1:0] arrival_cycle;

    wire             order_valid;
    wire             order_side;
    wire [`ID_W-1:0] order_id;
    wire [`PRICE_W-1:0] order_price;
    wire [`QTY_W-1:0]  order_qty;
    wire [`TS_W-1:0]   order_ts;
    wire [`CYC_W-1:0]  order_arrival;
    wire             stats_req;
    wire             err_valid;
    wire [3:0]       err_code;
    wire [`ID_W-1:0] err_id;

    integer pass_count;
    integer fail_count;

    // Latched pulse capturers for testbench verification
    reg        lat_order_valid;
    reg        lat_order_side;
    reg [15:0] lat_order_id;
    reg [15:0] lat_order_price;
    reg [15:0] lat_order_qty;
    reg        lat_stats_req;
    reg        lat_bench_start;
    reg        lat_err_valid;
    reg [3:0]  lat_err_code;

    wire        bench_start;
    wire [15:0] bench_count;
    wire [15:0] bench_seed;
    wire [15:0] bench_span;

    order_parser dut (
        .clk          (clk),
        .rst          (rst),
        .byte_valid   (byte_valid),
        .byte_data    (byte_data),
        .arrival_cycle(arrival_cycle),
        .order_valid  (order_valid),
        .order_side   (order_side),
        .order_id     (order_id),
        .order_price  (order_price),
        .order_qty    (order_qty),
        .order_ts     (order_ts),
        .order_arrival(order_arrival),
        .stats_req    (stats_req),
        .bench_start  (bench_start),
        .bench_count  (bench_count),
        .bench_seed   (bench_seed),
        .bench_span   (bench_span),
        .err_valid    (err_valid),
        .err_code     (err_code),
        .err_id       (err_id)
    );

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if (rst) begin
            lat_order_valid <= 0;
            lat_stats_req   <= 0;
            lat_bench_start <= 0;
            lat_err_valid   <= 0;
            lat_err_code    <= 0;
        end else begin
            if (order_valid) begin
                lat_order_valid <= 1'b1;
                lat_order_side  <= order_side;
                lat_order_id    <= order_id;
                lat_order_price <= order_price;
                lat_order_qty   <= order_qty;
            end
            if (stats_req) begin
                lat_stats_req <= 1'b1;
            end
            if (bench_start) begin
                lat_bench_start <= 1'b1;
            end
            if (err_valid) begin
                lat_err_valid <= 1'b1;
                lat_err_code  <= err_code;
            end
        end
    end

    task clear_latched;
        begin
            lat_order_valid <= 0;
            lat_stats_req   <= 0;
            lat_bench_start <= 0;
            lat_err_valid   <= 0;
            lat_err_code    <= 0;
        end
    endtask

    // Send a single byte pulse
    task inject_byte(input [7:0] b);
        begin
            @(posedge clk);
            byte_data  <= b;
            byte_valid <= 1'b1;
            @(posedge clk);
            byte_valid <= 1'b0;
        end
    endtask

    // Send an 11-byte packet
    task send_packet(
        input [7:0]  p_type,
        input [15:0] p_id,
        input [15:0] p_price,
        input [15:0] p_qty,
        input [15:0] p_ts,
        input        corrupt_chk
    );
        reg [7:0] chk;
        begin
            clear_latched();
            chk = p_type ^ p_id[15:8] ^ p_id[7:0] ^
                  p_price[15:8] ^ p_price[7:0] ^
                  p_qty[15:8]   ^ p_qty[7:0]   ^
                  p_ts[15:8]    ^ p_ts[7:0];

            if (corrupt_chk) chk = chk ^ 8'hFF;

            inject_byte(`PKT_HEADER_RX);
            inject_byte(p_type);
            inject_byte(p_id[15:8]);
            inject_byte(p_id[7:0]);
            inject_byte(p_price[15:8]);
            inject_byte(p_price[7:0]);
            inject_byte(p_qty[15:8]);
            inject_byte(p_qty[7:0]);
            inject_byte(p_ts[15:8]);
            inject_byte(p_ts[7:0]);
            inject_byte(chk);

            // Allow FSM to validate (VALIDATE state takes 1 cycle, then pulses on next)
            repeat (5) @(posedge clk);
        end
    endtask

    initial begin
        $dumpfile("sim_order_parser.vcd");
        $dumpvars(0, order_parser_tb);

        clk           = 0;
        rst           = 1;
        byte_valid    = 0;
        byte_data     = 8'h00;
        arrival_cycle = 32'd1000;
        pass_count    = 0;
        fail_count    = 0;
        clear_latched();

        repeat (5) @(posedge clk);
        rst = 0;
        repeat (5) @(posedge clk);

        $display("=== Starting order_parser Tests ===");

        // Test 1: Valid BUY packet
        send_packet(`PKT_TYPE_BUY, 16'h0001, 16'h0064, 16'h000A, 16'h0000, 0);
        if (lat_order_valid && lat_order_side == `SIDE_BUY && lat_order_id == 16'h0001 &&
            lat_order_price == 16'h0064 && lat_order_qty == 16'h000A) begin
            $display("[PASS] Valid BUY parsed correctly");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Valid BUY parsing failed");
            fail_count = fail_count + 1;
        end

        // Test 2: Valid SELL packet
        send_packet(`PKT_TYPE_SELL, 16'h0002, 16'h0050, 16'h0005, 16'h0000, 0);
        if (lat_order_valid && lat_order_side == `SIDE_SELL && lat_order_id == 16'h0002 &&
            lat_order_price == 16'h0050 && lat_order_qty == 16'h0005) begin
            $display("[PASS] Valid SELL parsed correctly");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Valid SELL parsing failed");
            fail_count = fail_count + 1;
        end

        // Test 3: STATS_REQUEST packet
        send_packet(`PKT_TYPE_STATS_REQ, 16'h0000, 16'h0000, 16'h0000, 16'h0000, 0);
        if (lat_stats_req && !lat_order_valid) begin
            $display("[PASS] STATS_REQUEST parsed correctly");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] STATS_REQUEST parsing failed");
            fail_count = fail_count + 1;
        end

        // Test 4: Bad checksum
        send_packet(`PKT_TYPE_BUY, 16'h0003, 16'h0064, 16'h000A, 16'h0000, 1);
        if (lat_err_valid && lat_err_code == `ERR_BAD_CHECKSUM && !lat_order_valid) begin
            $display("[PASS] Bad checksum error detected correctly (ERR_BAD_CHECKSUM)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Bad checksum error detection failed: err_valid=%b, code=%d", lat_err_valid, lat_err_code);
            fail_count = fail_count + 1;
        end

        // Test 5: Invalid packet type (0x05)
        send_packet(8'h05, 16'h0004, 16'h0064, 16'h000A, 16'h0000, 0);
        if (lat_err_valid && lat_err_code == `ERR_INVALID_TYPE && !lat_order_valid) begin
            $display("[PASS] Invalid type error detected (ERR_INVALID_TYPE)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Invalid type error failed: err_valid=%b, code=%d", lat_err_valid, lat_err_code);
            fail_count = fail_count + 1;
        end

        // Test 6: Zero price
        send_packet(`PKT_TYPE_BUY, 16'h0005, 16'h0000, 16'h000A, 16'h0000, 0);
        if (lat_err_valid && lat_err_code == `ERR_ZERO_PQ) begin
            $display("[PASS] Zero price error detected (ERR_ZERO_PQ)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Zero price error failed: err_valid=%b, code=%d", lat_err_valid, lat_err_code);
            fail_count = fail_count + 1;
        end

        // Test 7: Zero quantity
        send_packet(`PKT_TYPE_BUY, 16'h0006, 16'h0064, 16'h0000, 16'h0000, 0);
        if (lat_err_valid && lat_err_code == `ERR_ZERO_PQ) begin
            $display("[PASS] Zero quantity error detected (ERR_ZERO_PQ)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Zero quantity error failed: err_valid=%b, code=%d", lat_err_valid, lat_err_code);
            fail_count = fail_count + 1;
        end

        // Test 8: Garbage bytes before valid header
        clear_latched();
        inject_byte(8'hDE);
        inject_byte(8'hAD);
        inject_byte(8'hBE);
        inject_byte(8'hEF);
        send_packet(`PKT_TYPE_BUY, 16'h0007, 16'h0070, 16'h0002, 16'h0000, 0);
        if (lat_order_valid && lat_order_id == 16'h0007) begin
            $display("[PASS] Resync after garbage bytes succeeded");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Resync after garbage bytes failed");
            fail_count = fail_count + 1;
        end

        // Test 9: Inter-byte timeout
        clear_latched();
        inject_byte(`PKT_HEADER_RX);
        inject_byte(`PKT_TYPE_BUY);
        // Wait > TIMEOUT_CYCLES (100,000 cycles)
        repeat (100005) @(posedge clk);
        if (lat_err_valid && lat_err_code == `ERR_TIMEOUT) begin
            $display("[PASS] Inter-byte timeout detected (ERR_TIMEOUT)");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Inter-byte timeout failed: err_valid=%b, code=%d", lat_err_valid, lat_err_code);
            fail_count = fail_count + 1;
        end

        // Verify recovery after timeout
        send_packet(`PKT_TYPE_SELL, 16'h0008, 16'h0080, 16'h0004, 16'h0000, 0);
        if (lat_order_valid && lat_order_id == 16'h0008) begin
            $display("[PASS] Packet accepted immediately after timeout recovery");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Packet failed after timeout recovery");
            fail_count = fail_count + 1;
        end

        // Test 10: BENCH_START Packet (Type 0x04)
        clear_latched();
        send_packet(`PKT_TYPE_BENCH_START, 16'd100, 16'h1234, 16'd5, 16'h0000, 0);
        #1;
        if (lat_bench_start && bench_count == 16'd100 && bench_seed == 16'h1234 && bench_span == 16'd5) begin
            $display("[PASS] BENCH_START command accepted: count=100 seed=0x1234 span=5");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] BENCH_START command failed: start=%b count=%d seed=%h span=%d",
                     lat_bench_start, bench_count, bench_seed, bench_span);
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
