`timescale 1ns/1ps

// =============================================================================
// File        : fpga_top_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : End-to-end integration testbench for fpga_top over serial UART.
// =============================================================================

`include "me_defs.vh"

module fpga_top_tb;

    reg        clk;
    reg        btn_rst_n;
    reg        uart_rx_pin;
    wire       uart_tx_pin;
    wire [7:0] led;

    localparam BAUD_DIV = `CLK_FREQ_HZ / `BAUD_RATE; // 868 @ 100 MHz

    integer pass_count;
    integer fail_count;

    fpga_top dut (
        .clk        (clk),
        .btn_rst_n  (btn_rst_n),
        .uart_rx_pin(uart_rx_pin),
        .uart_tx_pin(uart_tx_pin),
        .led        (led)
    );

    // 100 MHz clock
    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // Background UART TX Sniffer using hardware uart_rx module
    // -------------------------------------------------------------------------
    wire [7:0] sniff_data;
    wire       sniff_valid;
    wire       sniff_frame_err;

    uart_rx u_sniff_rx (
        .clk      (clk),
        .rst      (!btn_rst_n),
        .rx       (uart_tx_pin),
        .data     (sniff_data),
        .valid    (sniff_valid),
        .frame_err(sniff_frame_err)
    );

    reg [7:0] captured_bytes [0:255];
    integer   captured_count;

    always @(posedge clk) begin
        if (!btn_rst_n) begin
            captured_count <= 0;
        end else if (sniff_valid) begin
            $display("SNIFFER: received 0x%02X at time %0t (count=%0d)", sniff_data, $time, captured_count);
            captured_bytes[captured_count] <= sniff_data;
            captured_count <= captured_count + 1;
        end
        if (sniff_frame_err) begin
            $display("SNIFFER: FRAME ERROR at time %0t", $time);
        end
    end

    // Helper task to wait until captured_count reaches target_count
    task wait_for_bytes(input integer target_count, input integer timeout_cycles);
        integer t;
        begin
            t = timeout_cycles;
            while (captured_count < target_count && t > 0) begin
                @(posedge clk);
                t = t - 1;
            end
            if (t == 0) begin
                $display("[FAIL] Timeout waiting for %0d bytes (got %0d)", target_count, captured_count);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // Send single UART byte onto uart_rx_pin
    task uart_send_byte(input [7:0] b);
        integer bit_idx;
        begin
            // Start bit
            uart_rx_pin <= 1'b0;
            repeat (BAUD_DIV) @(posedge clk);

            // 8 Data bits (LSB first)
            for (bit_idx = 0; bit_idx < 8; bit_idx = bit_idx + 1) begin
                uart_rx_pin <= b[bit_idx];
                repeat (BAUD_DIV) @(posedge clk);
            end

            // Stop bit
            uart_rx_pin <= 1'b1;
            repeat (BAUD_DIV) @(posedge clk);
        end
    endtask

    // Send 11-byte packet
    task uart_send_packet(
        input [7:0]  p_type,
        input [15:0] p_id,
        input [15:0] p_price,
        input [15:0] p_qty,
        input [15:0] p_ts,
        input        corrupt_chk
    );
        reg [7:0] chk;
        begin
            chk = p_type ^ p_id[15:8] ^ p_id[7:0] ^
                  p_price[15:8] ^ p_price[7:0] ^
                  p_qty[15:8]   ^ p_qty[7:0]   ^
                  p_ts[15:8]    ^ p_ts[7:0];

            if (corrupt_chk) chk = chk ^ 8'hFF;

            uart_send_byte(`PKT_HEADER_RX);
            uart_send_byte(p_type);
            uart_send_byte(p_id[15:8]);
            uart_send_byte(p_id[7:0]);
            uart_send_byte(p_price[15:8]);
            uart_send_byte(p_price[7:0]);
            uart_send_byte(p_qty[15:8]);
            uart_send_byte(p_qty[7:0]);
            uart_send_byte(p_ts[15:8]);
            uart_send_byte(p_ts[7:0]);
            uart_send_byte(chk);
        end
    endtask

    integer base_idx;

    initial begin
        $dumpfile("sim_fpga_top.vcd");
        $dumpvars(0, fpga_top_tb);

        clk         = 0;
        btn_rst_n   = 0; // Active-low button pressed
        uart_rx_pin = 1; // Idle high
        pass_count  = 0;
        fail_count  = 0;

        repeat (20) @(posedge clk);
        btn_rst_n   = 1; // Release reset button
        repeat (50) @(posedge clk);

        $display("=== Starting fpga_top End-to-End Tests ===");

        // Test 1: Power-on reset state
        if (uart_tx_pin === 1'b1 && led[4] === 1'b0) begin
            $display("[PASS] Reset state verified: UART TX idle high, error LED=0");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Reset state invalid: tx=%b, led[4]=%b", uart_tx_pin, led[4]);
            fail_count = fail_count + 1;
        end

        // Test 2: Unmatched BUY order {id=1, price=100, qty=10}
        $display("--- Sending unmatched BUY {id=1, price=100, qty=10} ---");
        uart_send_packet(`PKT_TYPE_BUY, 16'h0001, 16'd100, 16'd10, 16'd0, 0);

        // Wait a few bit periods for matching and insertion
        repeat (BAUD_DIV * 4) @(posedge clk);

        if (led[3] === 1'b1) begin
            $display("[PASS] Order resting on BUY side: buy_book_non_empty LED[3] is ON");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] LED[3] not ON after inserting resting BUY");
            fail_count = fail_count + 1;
        end

        // Test 3: Crossing SELL order {id=2, price=80, qty=10}
        // Should execute trade against resting BUY @ 100 for qty=10
        $display("--- Sending crossing SELL {id=2, price=80, qty=10} ---");
        base_idx = captured_count;
        uart_send_packet(`PKT_TYPE_SELL, 16'h0002, 16'd80, 16'd10, 16'd0, 0);

        // Expect TRADE packet on UART TX (12 bytes)
        wait_for_bytes(base_idx + 12, 1000000);

        begin : verify_trade
            reg [7:0] exp_chk;
            integer i;
            exp_chk = 8'd0;
            for (i = 1; i <= 10; i = i + 1) begin
                exp_chk = exp_chk ^ captured_bytes[base_idx + i];
            end

            if (captured_bytes[base_idx + 0] == `PKT_HEADER_TRADE &&
                {captured_bytes[base_idx + 1], captured_bytes[base_idx + 2]} == 16'h0001 &&
                {captured_bytes[base_idx + 3], captured_bytes[base_idx + 4]} == 16'h0002 &&
                {captured_bytes[base_idx + 5], captured_bytes[base_idx + 6]} == 16'd100  &&
                {captured_bytes[base_idx + 7], captured_bytes[base_idx + 8]} == 16'd10   &&
                captured_bytes[base_idx + 11] == exp_chk) begin
                $display("[PASS] TRADE packet verified: buy_id=1, sell_id=2, price=100, qty=10, chk=0x%02X", exp_chk);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] TRADE packet failed: header=0x%02X, buy_id=%0d, sell_id=%0d, price=%0d, qty=%0d, chk=0x%02X (exp 0x%02X)",
                         captured_bytes[base_idx + 0],
                         {captured_bytes[base_idx + 1], captured_bytes[base_idx + 2]},
                         {captured_bytes[base_idx + 3], captured_bytes[base_idx + 4]},
                         {captured_bytes[base_idx + 5], captured_bytes[base_idx + 6]},
                         {captured_bytes[base_idx + 7], captured_bytes[base_idx + 8]},
                         captured_bytes[base_idx + 11], exp_chk);
                fail_count = fail_count + 1;
            end
        end

        // Test 4: Send STATS_REQUEST
        $display("--- Sending STATS_REQUEST ---");
        base_idx = captured_count;
        uart_send_packet(`PKT_TYPE_STATS_REQ, 16'd0, 16'd0, 16'd0, 16'd0, 0);

        // Expect STATS packet (14 bytes) + STATS_EXT packet (16 bytes) = 30 bytes
        wait_for_bytes(base_idx + 30, 2000000);

        begin : verify_stats
            reg [7:0] exp_chk;
            integer k;
            exp_chk = 8'd0;
            for (k = 1; k <= 12; k = k + 1) begin
                exp_chk = exp_chk ^ captured_bytes[base_idx + k];
            end

            if (captured_bytes[base_idx + 0] == `PKT_HEADER_STATS &&
                {captured_bytes[base_idx + 1], captured_bytes[base_idx + 2], captured_bytes[base_idx + 3], captured_bytes[base_idx + 4]} == 32'd2 && // 2 orders processed
                {captured_bytes[base_idx + 5], captured_bytes[base_idx + 6], captured_bytes[base_idx + 7], captured_bytes[base_idx + 8]} == 32'd1 && // 1 trade executed
                captured_bytes[base_idx + 13] == exp_chk) begin
                $display("[PASS] STATS packet verified: orders=2, trades=1, active=%0d, chk=0x%02X",
                         {captured_bytes[base_idx + 9], captured_bytes[base_idx + 10], captured_bytes[base_idx + 11], captured_bytes[base_idx + 12]}, exp_chk);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] STATS packet verification failed: header=0x%02X, orders=%0d, trades=%0d",
                         captured_bytes[base_idx + 0],
                         {captured_bytes[base_idx + 1], captured_bytes[base_idx + 2], captured_bytes[base_idx + 3], captured_bytes[base_idx + 4]},
                         {captured_bytes[base_idx + 5], captured_bytes[base_idx + 6], captured_bytes[base_idx + 7], captured_bytes[base_idx + 8]});
                fail_count = fail_count + 1;
            end

            // Verify STATS_EXT
            exp_chk = 8'd0;
            for (k = 1; k <= 14; k = k + 1) begin
                exp_chk = exp_chk ^ captured_bytes[base_idx + 14 + k];
            end
            if (captured_bytes[base_idx + 14] == `PKT_HEADER_STATS_EXT &&
                captured_bytes[base_idx + 29] == exp_chk) begin
                $display("[PASS] STATS_EXT packet verified: min_lat=%0d, max_lat=%0d, chk=0x%02X",
                         {captured_bytes[base_idx + 15], captured_bytes[base_idx + 16]},
                         {captured_bytes[base_idx + 17], captured_bytes[base_idx + 18]}, exp_chk);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] STATS_EXT packet verification failed: header=0x%02X, chk=0x%02X (exp 0x%02X)",
                         captured_bytes[base_idx + 14], captured_bytes[base_idx + 29], exp_chk);
                fail_count = fail_count + 1;
            end
        end

        // Test 5: Corrupt checksum packet
        $display("--- Sending corrupt checksum packet ---");
        base_idx = captured_count;
        uart_send_packet(`PKT_TYPE_BUY, 16'h0009, 16'd150, 16'd1, 16'd0, 1); // Corrupt checksum

        // Expect ERROR packet (5 bytes)
        wait_for_bytes(base_idx + 5, 1000000);

        begin : verify_err
            reg [7:0] exp_chk;
            exp_chk = captured_bytes[base_idx + 1] ^ captured_bytes[base_idx + 2] ^ captured_bytes[base_idx + 3];

            if (captured_bytes[base_idx + 0] == `PKT_HEADER_ERR &&
                captured_bytes[base_idx + 1] == `ERR_BAD_CHECKSUM &&
                captured_bytes[base_idx + 4] == exp_chk &&
                led[4] === 1'b1) begin
                $display("[PASS] ERROR packet verified: code=ERR_BAD_CHECKSUM (1), sticky error LED[4] turned ON");
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] ERROR packet verification failed: header=0x%02X, code=%0d, led[4]=%b",
                         captured_bytes[base_idx + 0], captured_bytes[base_idx + 1], led[4]);
                fail_count = fail_count + 1;
            end
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
