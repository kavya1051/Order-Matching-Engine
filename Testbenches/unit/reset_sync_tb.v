// =============================================================================
// File        : reset_sync_tb.v
// Project     : FPGA Order Matching Engine — Verification
// Purpose     : Unit testbench for reset_sync.v.
//               Verifies asynchronous assertion and 2-cycle synchronous release.
// =============================================================================

`timescale 1ns / 1ps

module reset_sync_tb;

    reg  clk;
    reg  btn_rst_n;
    wire rst;

    reset_sync u_dut (
        .clk      (clk),
        .btn_rst_n(btn_rst_n),
        .rst      (rst)
    );

    always #5 clk = ~clk;

    integer errors = 0;

    task check(input condition, input [255:0] msg);
        if (!condition) begin
            $display("ERROR at time %0t: %0s", $time, msg);
            errors = errors + 1;
        end
    endtask

    initial begin
        clk = 0;
        btn_rst_n = 1; // deasserted initially
        #20;

        // Test 1: Asynchronous assert (btn_rst_n = 0 mid-clock)
        #3;
        btn_rst_n = 0;
        #1;
        check(rst == 1, "Async assert: rst went high immediately without waiting for clock edge");

        // Hold for 30ns
        #30;

        // Test 2: Synchronous release (btn_rst_n = 1)
        @(posedge clk);
        #1;
        btn_rst_n = 1;

        // rst must remain 1 for 1 cycle
        @(posedge clk);
        #1;
        check(rst == 1, "Sync release: rst remains 1 on first clock edge");

        // rst goes low on 2nd clock edge
        @(posedge clk);
        #1;
        check(rst == 0, "Sync release: rst went low on 2nd clock edge");

        #50;
        if (errors == 0)
            $display("PASS: reset_sync_tb (All assertions passed!)");
        else
            $display("FAIL: reset_sync_tb (%0d errors detected)", errors);

        $finish;
    end

endmodule
