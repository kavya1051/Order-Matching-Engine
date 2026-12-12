`timescale 1ns/1ps

// =============================================================================
// File        : uart_loopback_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking testbench for uart_tx and uart_rx wired in loopback.
// =============================================================================

`include "me_defs.vh"

module uart_loopback_tb;

    reg        clk;
    reg        rst;
    reg        tx_valid;
    reg  [7:0] tx_data;
    wire       tx_ready;
    wire       tx_serial;

    reg        rx_override;
    reg        rx_override_val;
    wire       rx_serial = rx_override ? rx_override_val : tx_serial;

    wire [7:0] rx_data;
    wire       rx_valid;
    wire       rx_frame_err;

    integer pass_count;
    integer fail_count;

    // Instantiate DUTs
    uart_tx u_tx (
        .clk     (clk),
        .rst     (rst),
        .tx_valid(tx_valid),
        .tx_data (tx_data),
        .tx_ready(tx_ready),
        .tx      (tx_serial)
    );

    uart_rx u_rx (
        .clk      (clk),
        .rst      (rst),
        .rx       (rx_serial),
        .data     (rx_data),
        .valid    (rx_valid),
        .frame_err(rx_frame_err)
    );

    // 100 MHz clock generation (10 ns period)
    always #5 clk = ~clk;

    // Task to send a byte and wait for it on RX
    task send_and_check_byte(input [7:0] byte_to_send);
        integer timeout;
        begin
            @(posedge clk);
            while (!tx_ready) @(posedge clk);

            tx_data  <= byte_to_send;
            tx_valid <= 1'b1;
            @(posedge clk);
            tx_valid <= 1'b0;

            // Wait for rx_valid with timeout (~12 bit periods = 12 * 868 * 10ns ≈ 104us)
            timeout = 15000;
            while (!rx_valid && timeout > 0) begin
                @(posedge clk);
                timeout = timeout - 1;
            end

            if (timeout == 0) begin
                $display("[FAIL] Timeout waiting for byte 0x%02X", byte_to_send);
                fail_count = fail_count + 1;
            end else if (rx_data !== byte_to_send) begin
                $display("[FAIL] Sent 0x%02X, received 0x%02X", byte_to_send, rx_data);
                fail_count = fail_count + 1;
            end else if (rx_frame_err) begin
                $display("[FAIL] Frame error on byte 0x%02X", byte_to_send);
                fail_count = fail_count + 1;
            end else begin
                $display("[PASS] Successfully sent and received 0x%02X", byte_to_send);
                pass_count = pass_count + 1;
            end
        end
    endtask

    reg seen_frame_err;
    always @(posedge clk) begin
        if (rst) seen_frame_err <= 1'b0;
        else if (rx_frame_err) seen_frame_err <= 1'b1;
    end

    initial begin
        $dumpfile("sim_uart_loopback.vcd");
        $dumpvars(0, uart_loopback_tb);

        clk             = 0;
        rst             = 1;
        tx_valid        = 0;
        tx_data         = 8'h00;
        rx_override     = 0;
        rx_override_val = 1;
        pass_count      = 0;
        fail_count      = 0;

        // Apply reset for 5 cycles
        repeat (5) @(posedge clk);
        rst = 0;
        repeat (10) @(posedge clk);

        $display("=== Starting UART Loopback Tests ===");

        // Test 1: Single byte 0xA5
        $display("--- Test 1: Single byte round-trip (0xA5) ---");
        send_and_check_byte(8'hA5);

        // Test 2: Specific values (0x00, 0xFF, 0x55)
        $display("--- Test 2: Patterns 0x00, 0xFF, 0x55 ---");
        send_and_check_byte(8'h00);
        send_and_check_byte(8'hFF);
        send_and_check_byte(8'h55);

        // Test 3: tx_ready check
        $display("--- Test 3: tx_ready deassertion check ---");
        @(posedge clk);
        if (tx_ready) begin
            tx_data  <= 8'h33;
            tx_valid <= 1'b1;
            @(posedge clk);
            tx_valid <= 1'b0;
            #1;
            if (!tx_ready) begin
                $display("[PASS] tx_ready deasserted upon transmission start");
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] tx_ready remained asserted during transmission");
                fail_count = fail_count + 1;
            end
            // Wait for byte to finish
            while (!rx_valid) @(posedge clk);
        end

        // Test 4: Back-to-back bytes (0xDE, 0xAD)
        $display("--- Test 4: Back-to-back bytes (0xDE, 0xAD) ---");
        send_and_check_byte(8'hDE);
        send_and_check_byte(8'hAD);

        // Test 5: Frame error injection (forcing rx low during stop bit)
        $display("--- Test 5: Frame error injection ---");
        seen_frame_err = 0;
        @(posedge clk);
        while (!tx_ready) @(posedge clk);
        tx_data  <= 8'h5A;
        tx_valid <= 1'b1;
        @(posedge clk);
        tx_valid <= 1'b0;

        // Wait for start bit + 8 data bits = 9.0 bit times ≈ 9 * 868 cycles ≈ 7812 cycles
        repeat (7812) @(posedge clk);
        // Corrupt stop bit
        rx_override = 1;
        rx_override_val = 0;
        repeat (868) @(posedge clk);
        rx_override = 0;

        // Wait a few cycles and verify frame_err asserted
        repeat (100) @(posedge clk);
        if (seen_frame_err) begin
            $display("[PASS] Frame error correctly detected on corrupt stop bit");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Frame error was NOT detected on corrupt stop bit");
            fail_count = fail_count + 1;
        end

        $display("=== RESULTS: %0d PASSED, %0d FAILED ===", pass_count, fail_count);
        $finish;
    end

endmodule
