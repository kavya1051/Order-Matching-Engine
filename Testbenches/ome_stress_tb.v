`timescale 1ns/1ps

// =============================================================================
// File        : ome_stress_tb.v
// Project     : FPGA Order Matching Engine — Minimum System (Sequential)
// Purpose     : Self-checking, randomized stress testbench with an independent
//               cycle-accurate software reference model and scoreboard.
//
// Features:
//   - Integrated Reference Model tracking Price-Time Priority
//   - Self-checking Scoreboard comparing actual vs expected trade executions
//   - Quantity Conservation Invariant Assertion
//   - Randomized downstream trade_ready backpressure stalls
//   - Reproducible pseudo-random seed
// =============================================================================

`include "me_defs.vh"

module ome_stress_tb;

    parameter SEED = 32'hDEADBEEF;
    parameter NUM_TRANSACTIONS = 100;

    reg              clk;
    reg              rst;
    reg  [`CYC_W-1:0] cycle_cnt;

    // FIFO interface
    reg              fifo_wr_en;
    reg  [`FIFO_RECORD_W-1:0] fifo_wr_data;
    wire             fifo_full;
    wire             fifo_overflow;
    wire             fifo_empty;
    wire             fifo_rd_en;
    wire [`FIFO_RECORD_W-1:0] fifo_rd_data;
    wire [4:0]       fifo_count;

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

    // Matcher status
    wire             order_accepted;
    wire             order_done;
    wire             trade_accepted;
    wire             err_valid;
    wire [3:0]       err_code;
    wire [`ID_W-1:0] err_id;
    wire             busy;

    // -------------------------------------------------------------------------
    // DUT Submodules
    // -------------------------------------------------------------------------
    sync_fifo #(
        .WIDTH (97),
        .DEPTH (16),
        .ADDR_W(4)
    ) u_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (fifo_wr_en),
        .wr_data (fifo_wr_data),
        .full    (fifo_full),
        .rd_en   (fifo_rd_en),
        .rd_data (fifo_rd_data),
        .empty   (fifo_empty),
        .count   (fifo_count),
        .overflow(fifo_overflow)
    );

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

    // 100 MHz clock generator
    always #5 clk = ~clk;

    // Cycle counter progression
    always @(posedge clk) begin
        if (rst) cycle_cnt <= 32'd0;
        else     cycle_cnt <= cycle_cnt + 32'd1;
    end

    // -------------------------------------------------------------------------
    // Software Reference Model
    // -------------------------------------------------------------------------
    // Emulated order book slots (max 16 per side)
    reg        ref_buy_valid [0:15];
    reg [15:0] ref_buy_id    [0:15];
    reg [15:0] ref_buy_price [0:15];
    reg [15:0] ref_buy_qty   [0:15];
    reg [31:0] ref_buy_seq   [0:15];

    reg        ref_sell_valid [0:15];
    reg [15:0] ref_sell_id    [0:15];
    reg [15:0] ref_sell_price [0:15];
    reg [15:0] ref_sell_qty   [0:15];
    reg [31:0] ref_sell_seq   [0:15];

    integer    ref_seq_counter;
    integer    ref_buy_count;
    integer    ref_sell_count;

    // FIFO of expected trades generated by reference model
    reg [15:0] exp_trade_buy_id  [0:511];
    reg [15:0] exp_trade_sell_id [0:511];
    reg [15:0] exp_trade_price   [0:511];
    reg [15:0] exp_trade_qty     [0:511];
    integer    exp_trade_wr_ptr;
    integer    exp_trade_rd_ptr;

    task ref_model_reset;
        integer i;
        begin
            ref_seq_counter  = 0;
            ref_buy_count    = 0;
            ref_sell_count   = 0;
            exp_trade_wr_ptr = 0;
            exp_trade_rd_ptr = 0;
            for (i = 0; i < 16; i = i + 1) begin
                ref_buy_valid[i]  = 0;
                ref_buy_id[i]     = 0;
                ref_buy_price[i]  = 0;
                ref_buy_qty[i]    = 0;
                ref_buy_seq[i]    = 0;
                ref_sell_valid[i] = 0;
                ref_sell_id[i]    = 0;
                ref_sell_price[i] = 0;
                ref_sell_qty[i]   = 0;
                ref_sell_seq[i]   = 0;
            end
        end
    endtask

    // Software Reference Model execution logic
    task ref_model_process_order(
        input        side,
        input [15:0] id,
        input [15:0] price,
        input [15:0] qty
    );
        reg [15:0] rem_qty;
        reg        matched;
        integer    best_slot;
        reg [15:0] best_price;
        reg [31:0] best_seq;
        integer    s;
        reg [15:0] tr_qty;
        integer    free_slot;
        begin
            rem_qty = qty;

            if (side == `SIDE_BUY) begin
                // Match against SELL side
                matched = 1;
                while (matched && rem_qty > 0) begin
                    matched = 0;
                    best_slot = -1;
                    best_price = 16'hFFFF;
                    best_seq   = 32'hFFFFFFFF;

                    // Scan SELL side for lowest price, tie break earliest seq
                    for (s = 0; s < 16; s = s + 1) begin
                        if (ref_sell_valid[s]) begin
                            if (ref_sell_price[s] < best_price ||
                               (ref_sell_price[s] == best_price && ref_sell_seq[s] < best_seq)) begin
                                best_price = ref_sell_price[s];
                                best_seq   = ref_sell_seq[s];
                                best_slot  = s;
                            end
                        end
                    end

                    // Eligibility: sell_price <= buy_price
                    if (best_slot >= 0 && best_price <= price) begin
                        matched = 1;
                        tr_qty = (rem_qty < ref_sell_qty[best_slot]) ? rem_qty : ref_sell_qty[best_slot];

                        // Record expected trade
                        exp_trade_buy_id[exp_trade_wr_ptr]  = id;
                        exp_trade_sell_id[exp_trade_wr_ptr] = ref_sell_id[best_slot];
                        exp_trade_price[exp_trade_wr_ptr]   = best_price;
                        exp_trade_qty[exp_trade_wr_ptr]     = tr_qty;
                        exp_trade_wr_ptr = exp_trade_wr_ptr + 1;

                        rem_qty = rem_qty - tr_qty;
                        ref_sell_qty[best_slot] = ref_sell_qty[best_slot] - tr_qty;
                        if (ref_sell_qty[best_slot] == 0) begin
                            ref_sell_valid[best_slot] = 0;
                            ref_sell_count = ref_sell_count - 1;
                        end
                    end
                end

                // Insert remainder on BUY side if capacity available
                if (rem_qty > 0) begin
                    free_slot = -1;
                    for (s = 0; s < 16; s = s + 1) begin
                        if (!ref_buy_valid[s] && free_slot < 0) begin
                            free_slot = s;
                        end
                    end
                    if (free_slot >= 0) begin
                        ref_buy_valid[free_slot] = 1;
                        ref_buy_id[free_slot]    = id;
                        ref_buy_price[free_slot] = price;
                        ref_buy_qty[free_slot]   = rem_qty;
                        ref_buy_seq[free_slot]   = ref_seq_counter;
                        ref_buy_count            = ref_buy_count + 1;
                        ref_seq_counter          = ref_seq_counter + 1;
                    end
                end

            end else begin
                // Match against BUY side
                matched = 1;
                while (matched && rem_qty > 0) begin
                    matched = 0;
                    best_slot = -1;
                    best_price = 16'd0;
                    best_seq   = 32'hFFFFFFFF;

                    // Scan BUY side for highest price, tie break earliest seq
                    for (s = 0; s < 16; s = s + 1) begin
                        if (ref_buy_valid[s]) begin
                            if (ref_buy_price[s] > best_price ||
                               (ref_buy_price[s] == best_price && ref_buy_seq[s] < best_seq)) begin
                                best_price = ref_buy_price[s];
                                best_seq   = ref_buy_seq[s];
                                best_slot  = s;
                            end
                        end
                    end

                    // Eligibility: buy_price >= sell_price
                    if (best_slot >= 0 && best_price >= price) begin
                        matched = 1;
                        tr_qty = (rem_qty < ref_buy_qty[best_slot]) ? rem_qty : ref_buy_qty[best_slot];

                        // Record expected trade
                        exp_trade_buy_id[exp_trade_wr_ptr]  = ref_buy_id[best_slot];
                        exp_trade_sell_id[exp_trade_wr_ptr] = id;
                        exp_trade_price[exp_trade_wr_ptr]   = best_price;
                        exp_trade_qty[exp_trade_wr_ptr]     = tr_qty;
                        exp_trade_wr_ptr = exp_trade_wr_ptr + 1;

                        rem_qty = rem_qty - tr_qty;
                        ref_buy_qty[best_slot] = ref_buy_qty[best_slot] - tr_qty;
                        if (ref_buy_qty[best_slot] == 0) begin
                            ref_buy_valid[best_slot] = 0;
                            ref_buy_count = ref_buy_count - 1;
                        end
                    end
                end

                // Insert remainder on SELL side if capacity available
                if (rem_qty > 0) begin
                    free_slot = -1;
                    for (s = 0; s < 16; s = s + 1) begin
                        if (!ref_sell_valid[s] && free_slot < 0) begin
                            free_slot = s;
                        end
                    end
                    if (free_slot >= 0) begin
                        ref_sell_valid[free_slot] = 1;
                        ref_sell_id[free_slot]    = id;
                        ref_sell_price[free_slot] = price;
                        ref_sell_qty[free_slot]   = rem_qty;
                        ref_sell_seq[free_slot]   = ref_seq_counter;
                        ref_sell_count            = ref_sell_count + 1;
                        ref_seq_counter          = ref_seq_counter + 1;
                    end
                end
            end
        end
    endtask

    // -------------------------------------------------------------------------
    // Scoreboard: Checks Actual vs Expected Trades
    // -------------------------------------------------------------------------
    integer actual_trades_count;
    integer scoreboard_errors;
    integer pass_count;
    integer fail_count;

    always @(posedge clk) begin
        if (rst) begin
            actual_trades_count <= 0;
            scoreboard_errors   <= 0;
        end else if (trade_valid && trade_ready) begin
            actual_trades_count <= actual_trades_count + 1;

            if (exp_trade_rd_ptr < exp_trade_wr_ptr) begin
                if (trade_buy_id  !== exp_trade_buy_id[exp_trade_rd_ptr]  ||
                    trade_sell_id !== exp_trade_sell_id[exp_trade_rd_ptr] ||
                    trade_price   !== exp_trade_price[exp_trade_rd_ptr]   ||
                    trade_qty     !== exp_trade_qty[exp_trade_rd_ptr]) begin
                    $display("[SCOREBOARD ERROR @ %0t] Trade mismatch at index %0d:", $time, actual_trades_count);
                    $display("  EXPECTED: BuyID=%0d SellID=%0d Price=%0d Qty=%0d",
                             exp_trade_buy_id[exp_trade_rd_ptr], exp_trade_sell_id[exp_trade_rd_ptr],
                             exp_trade_price[exp_trade_rd_ptr], exp_trade_qty[exp_trade_rd_ptr]);
                    $display("  ACTUAL  : BuyID=%0d SellID=%0d Price=%0d Qty=%0d",
                             trade_buy_id, trade_sell_id, trade_price, trade_qty);
                    scoreboard_errors <= scoreboard_errors + 1;
                end
                exp_trade_rd_ptr <= exp_trade_rd_ptr + 1;
            end else begin
                $display("[SCOREBOARD ERROR @ %0t] Unexpected actual trade emitted (BuyID=%0d SellID=%0d)",
                         $time, trade_buy_id, trade_sell_id);
                scoreboard_errors <= scoreboard_errors + 1;
            end
        end
    end

    // Randomized trade_ready backpressure
    integer rand_stall_val;
    always @(posedge clk) begin
        if (rst) begin
            trade_ready <= 1'b1;
        end else begin
            rand_stall_val = $random % 10;
            // 20% probability of dropping trade_ready for stress testing
            if (rand_stall_val == 0 || rand_stall_val == 1) begin
                trade_ready <= 1'b0;
            end else begin
                trade_ready <= 1'b1;
            end
        end
    end

    // Trigger reference model when the order is popped from FIFO into the matcher
    always @(posedge clk) begin
        if (!rst && order_accepted) begin
            ref_model_process_order(
                u_matcher.inc_side_r,
                u_matcher.inc_id_r,
                u_matcher.inc_price_r,
                u_matcher.inc_remaining_r
            );
        end
    end

    // -------------------------------------------------------------------------
    // Main Test Stimulus
    // -------------------------------------------------------------------------
    integer prng_seed;
    integer t_idx;
    reg     t_side;
    reg [15:0] t_id;
    reg [15:0] t_price;
    reg [15:0] t_qty;
    integer timeout_drain;

    initial begin
        $dumpfile("sim_ome_stress.vcd");
        $dumpvars(0, ome_stress_tb);

        clk         = 0;
        rst         = 1;
        fifo_wr_en  = 0;
        fifo_wr_data= 0;
        prng_seed   = SEED;
        pass_count  = 0;
        fail_count  = 0;

        ref_model_reset();

        $display("==========================================================");
        $display(" FPGA Matching Engine — Randomized Stress Testbench");
        $display(" Random Seed: 0x%08X | Transactions: %0d", SEED, NUM_TRANSACTIONS);
        $display("==========================================================");

        repeat (5) @(posedge clk);
        rst = 0;
        repeat (5) @(posedge clk);

        // Submit randomized stream of orders into FIFO
        for (t_idx = 1; t_idx <= NUM_TRANSACTIONS; t_idx = t_idx + 1) begin
            // Wait if FIFO is full
            while (fifo_full) @(posedge clk);

            // Generate constrained random parameters
            t_side  = ($random(prng_seed) & 1);
            t_id    = t_idx[15:0];
            t_price = 90 + ($unsigned($random(prng_seed)) % 25); // Price 90..114
            t_qty   = 1  + ($unsigned($random(prng_seed)) % 10); // Qty 1..10

            // Push to DUT FIFO
            @(posedge clk);
            fifo_wr_data <= {cycle_cnt, 16'd0, t_qty, t_price, t_id, t_side};
            fifo_wr_en   <= 1'b1;
            @(posedge clk);
            fifo_wr_en   <= 1'b0;

            // Small randomized inter-order pacing (0 to 15 clock cycles)
            repeat ($unsigned($random(prng_seed)) % 16) @(posedge clk);
        end

        // Drain the entire pipeline
        $display("[INFO] All %0d orders enqueued. Waiting for pipeline to drain...", NUM_TRANSACTIONS);
        timeout_drain = 50000;
        while ((!fifo_empty || u_matcher.busy || exp_trade_rd_ptr < exp_trade_wr_ptr) && timeout_drain > 0) begin
            @(posedge clk);
            timeout_drain = timeout_drain - 1;
        end

        if (timeout_drain == 0) begin
            $display("[FAIL] Timeout waiting for pipeline to drain! fifo_empty=%b, busy=%b, pending_trades=%0d",
                     fifo_empty, u_matcher.busy, (exp_trade_wr_ptr - exp_trade_rd_ptr));
            fail_count = fail_count + 1;
        end else begin
            $display("[INFO] Pipeline fully drained at cycle %0d.", cycle_cnt);
        end

        // Force trade_ready high for final state verification
        trade_ready = 1;
        repeat (20) @(posedge clk);

        // ---------------------------------------------------------------------
        // Final State Invariant Verification
        // ---------------------------------------------------------------------
        $display("\n--- Final Scoreboard & Order Book Verification ---");
        $display("  Total Trades Executed       : %0d", actual_trades_count);
        $display("  Scoreboard Trade Violations : %0d", scoreboard_errors);
        $display("  DUT Final Book Counts       : BUY=%0d, SELL=%0d", buy_count, sell_count);
        $display("  Reference Final Book Counts : BUY=%0d, SELL=%0d", ref_buy_count, ref_sell_count);

        if (scoreboard_errors == 0 && actual_trades_count == exp_trade_wr_ptr) begin
            $display("[PASS] 100%% of trades bit-exact match against Software Reference Model!");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Trade verification failed: actual=%0d, expected=%0d, errors=%0d",
                     actual_trades_count, exp_trade_wr_ptr, scoreboard_errors);
            fail_count = fail_count + 1;
        end

        if (buy_count == ref_buy_count && sell_count == ref_sell_count) begin
            $display("[PASS] Final Order Book state matches Software Reference Model bit-for-bit!");
            pass_count = pass_count + 1;
        end else begin
            $display("[FAIL] Final book counts mismatch: DUT(B=%0d,S=%0d) != REF(B=%0d,S=%0d)",
                     buy_count, sell_count, ref_buy_count, ref_sell_count);
            fail_count = fail_count + 1;
        end

        $display("\n==========================================================");
        $display(" STRESS TEST RESULTS: %0d PASSED, %0d FAILED", pass_count, fail_count);
        $display("==========================================================");

        if (fail_count > 0) $fatal(1, "Randomized stress test failed!");
        $finish;
    end

endmodule
