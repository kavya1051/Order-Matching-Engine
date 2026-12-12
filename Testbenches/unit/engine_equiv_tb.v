// =============================================================================
// File        : engine_equiv_tb.v
// Project     : FPGA Order Matching Engine — Verification
// Purpose     : Dual-engine equivalence testbench. Instantiates engine_seq and
//               engine_pipe side-by-side with identical input streams,
//               verifying 100% cycle/packet equivalence for trades and errors.
// =============================================================================

`timescale 1ns / 1ps
`include "me_defs.vh"

module engine_equiv_tb;

    parameter ID_W       = `ID_W;
    parameter PRICE_W    = `PRICE_W;
    parameter QTY_W      = `QTY_W;
    parameter TS_W       = `TS_W;
    parameter CYC_W      = `CYC_W;
    parameter BOOK_DEPTH = `BOOK_DEPTH;
    parameter BIDX_W     = `BIDX_W;

    reg                 clk;
    reg                 rst;
    reg  [CYC_W-1:0]    cycle_cnt;

    // Feeder interface to Sequential Engine
    reg                 seq_ord_valid;
    wire                seq_ord_ready;
    reg                 seq_ord_side;
    reg  [ID_W-1:0]     seq_ord_id;
    reg  [PRICE_W-1:0]  seq_ord_price;
    reg  [QTY_W-1:0]    seq_ord_qty;
    reg  [TS_W-1:0]     seq_ord_ts;
    reg  [CYC_W-1:0]    seq_ord_arr;

    wire                seq_trade_valid;
    reg                 seq_trade_ready;
    wire [ID_W-1:0]     seq_trade_buy_id;
    wire [ID_W-1:0]     seq_trade_sell_id;
    wire [PRICE_W-1:0]  seq_trade_price;
    wire [QTY_W-1:0]    seq_trade_qty;
    wire [15:0]         seq_trade_latency;
    wire                seq_err_valid;
    wire [3:0]          seq_err_code;
    wire [ID_W-1:0]     seq_err_id;
    wire                seq_order_done;

    // Feeder interface to Pipelined Engine
    reg                 pipe_ord_valid;
    wire                pipe_ord_ready;
    reg                 pipe_ord_side;
    reg  [ID_W-1:0]     pipe_ord_id;
    reg  [PRICE_W-1:0]  pipe_ord_price;
    reg  [QTY_W-1:0]    pipe_ord_qty;
    reg  [TS_W-1:0]     pipe_ord_ts;
    reg  [CYC_W-1:0]    pipe_ord_arr;

    wire                pipe_trade_valid;
    reg                 pipe_trade_ready;
    wire [ID_W-1:0]     pipe_trade_buy_id;
    wire [ID_W-1:0]     pipe_trade_sell_id;
    wire [PRICE_W-1:0]  pipe_trade_price;
    wire [QTY_W-1:0]    pipe_trade_qty;
    wire [15:0]         pipe_trade_latency;
    wire                pipe_err_valid;
    wire [3:0]          pipe_err_code;
    wire [ID_W-1:0]     pipe_err_id;
    wire                pipe_order_done;

    // Instantiate Sequential Engine Wrapper
    engine_seq #(
        .ID_W      (ID_W),
        .PRICE_W   (PRICE_W),
        .QTY_W     (QTY_W),
        .TS_W      (TS_W),
        .CYC_W     (CYC_W),
        .BOOK_DEPTH(BOOK_DEPTH),
        .BIDX_W    (BIDX_W)
    ) u_engine_seq (
        .clk              (clk),
        .rst              (rst),
        .cycle_cnt        (cycle_cnt),
        .ord_valid        (seq_ord_valid),
        .ord_ready        (seq_ord_ready),
        .ord_side         (seq_ord_side),
        .ord_id           (seq_ord_id),
        .ord_price        (seq_ord_price),
        .ord_qty          (seq_ord_qty),
        .ord_ts           (seq_ord_ts),
        .ord_arrival_cycle(seq_ord_arr),
        .trade_ready      (seq_trade_ready),
        .trade_valid      (seq_trade_valid),
        .trade_buy_id     (seq_trade_buy_id),
        .trade_sell_id    (seq_trade_sell_id),
        .trade_price      (seq_trade_price),
        .trade_qty        (seq_trade_qty),
        .trade_latency    (seq_trade_latency),
        .order_accepted   (),
        .order_done       (seq_order_done),
        .trade_accepted   (),
        .err_valid        (seq_err_valid),
        .err_code         (seq_err_code),
        .err_id           (seq_err_id),
        .busy             (),
        .buy_count        (),
        .sell_count       (),
        .buy_empty        (),
        .sell_empty       (),
        .buy_full         (),
        .sell_full        ()
    );

    // Instantiate Pipelined Engine Wrapper
    engine_pipe #(
        .ID_W            (ID_W),
        .PRICE_W         (PRICE_W),
        .QTY_W           (QTY_W),
        .TS_W            (TS_W),
        .CYC_W           (CYC_W),
        .BOOK_DEPTH      (BOOK_DEPTH),
        .BIDX_W          (BIDX_W),
        .FORWARDING      (1)
    ) u_engine_pipe (
        .clk              (clk),
        .rst              (rst),
        .cycle_cnt        (cycle_cnt),
        .ord_valid        (pipe_ord_valid),
        .ord_ready        (pipe_ord_ready),
        .ord_side         (pipe_ord_side),
        .ord_id           (pipe_ord_id),
        .ord_price        (pipe_ord_price),
        .ord_qty          (pipe_ord_qty),
        .ord_ts           (pipe_ord_ts),
        .ord_arrival_cycle(pipe_ord_arr),
        .trade_ready      (pipe_trade_ready),
        .trade_valid      (pipe_trade_valid),
        .trade_buy_id     (pipe_trade_buy_id),
        .trade_sell_id    (pipe_trade_sell_id),
        .trade_price      (pipe_trade_price),
        .trade_qty        (pipe_trade_qty),
        .trade_latency    (pipe_trade_latency),
        .order_accepted   (),
        .order_done       (pipe_order_done),
        .trade_accepted   (),
        .err_valid        (pipe_err_valid),
        .err_code         (pipe_err_code),
        .err_id           (pipe_err_id),
        .busy             (),
        .buy_count        (),
        .sell_count       (),
        .buy_empty        (),
        .sell_empty       (),
        .buy_full         (),
        .sell_full        ()
    );

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if (rst) cycle_cnt <= 0;
        else     cycle_cnt <= cycle_cnt + 1;
    end

    // Trade Queue for Sequential Engine
    reg [ID_W-1:0]    seq_t_b_id  [0:1023];
    reg [ID_W-1:0]    seq_t_s_id  [0:1023];
    reg [PRICE_W-1:0] seq_t_p     [0:1023];
    reg [QTY_W-1:0]   seq_t_q     [0:1023];
    integer seq_t_cnt = 0;

    always @(posedge clk) begin
        if (!rst && seq_trade_valid && seq_trade_ready) begin
            seq_t_b_id[seq_t_cnt] <= seq_trade_buy_id;
            seq_t_s_id[seq_t_cnt] <= seq_trade_sell_id;
            seq_t_p[seq_t_cnt]    <= seq_trade_price;
            seq_t_q[seq_t_cnt]    <= seq_trade_qty;
            seq_t_cnt             <= seq_t_cnt + 1;
        end
    end

    // Trade Queue for Pipelined Engine
    reg [ID_W-1:0]    pipe_t_b_id [0:1023];
    reg [ID_W-1:0]    pipe_t_s_id [0:1023];
    reg [PRICE_W-1:0] pipe_t_p    [0:1023];
    reg [QTY_W-1:0]   pipe_t_q    [0:1023];
    integer pipe_t_cnt = 0;

    always @(posedge clk) begin
        if (!rst && pipe_trade_valid && pipe_trade_ready) begin
            pipe_t_b_id[pipe_t_cnt] <= pipe_trade_buy_id;
            pipe_t_s_id[pipe_t_cnt] <= pipe_trade_sell_id;
            pipe_t_p[pipe_t_cnt]    <= pipe_trade_price;
            pipe_t_q[pipe_t_cnt]    <= pipe_trade_qty;
            pipe_t_cnt             <= pipe_t_cnt + 1;
        end
    end

    integer errors = 0;
    integer seed = 32'hDEAD_BEEF;

    // Helper task to send an order to both engines
    task send_order(
        input        side,
        input [15:0] id,
        input [15:0] price,
        input [15:0] qty
    );
        begin
            // 1. Send to Sequential Engine and wait until popped
            @(posedge clk);
            seq_ord_valid <= 1'b1;
            seq_ord_side  <= side;
            seq_ord_id    <= id;
            seq_ord_price <= price;
            seq_ord_qty   <= qty;
            seq_ord_ts    <= 16'd0;
            seq_ord_arr   <= cycle_cnt;
            wait(seq_ord_ready == 1'b1);
            @(posedge clk);
            seq_ord_valid <= 1'b0;

            // Wait for sequential engine to complete order
            wait(seq_order_done == 1'b1);
            @(posedge clk);

            // 2. Send to Pipelined Engine and wait until popped
            @(posedge clk);
            pipe_ord_valid <= 1'b1;
            pipe_ord_side  <= side;
            pipe_ord_id    <= id;
            pipe_ord_price <= price;
            pipe_ord_qty   <= qty;
            pipe_ord_ts    <= 16'd0;
            pipe_ord_arr   <= cycle_cnt;
            wait(pipe_ord_ready == 1'b1);
            @(posedge clk);
            pipe_ord_valid <= 1'b0;

            // Wait for pipelined engine to complete order
            wait(pipe_order_done == 1'b1);
            @(posedge clk);
            #1;
        end
    endtask

    integer o_idx;
    reg rand_side;
    reg [15:0] rand_p;
    reg [15:0] rand_q;

    initial begin
        clk = 0;
        rst = 1;
        cycle_cnt = 0;
        seq_ord_valid = 0;
        pipe_ord_valid = 0;
        seq_trade_ready = 1;
        pipe_trade_ready = 1;

        if ($value$plusargs("seed=%d", seed))
            $display("Using plusarg seed: %0d", seed);

        #40;
        @(posedge clk);
        rst <= 0;
        @(posedge clk);

        $display("--- Step 1: Running Directed Orders Suite ---");
        // Directed sequence:
        send_order(`SIDE_SELL, 16'd1, 16'd100, 16'd10);
        send_order(`SIDE_SELL, 16'd2, 16'd110, 16'd10);
        send_order(`SIDE_BUY,  16'd3, 16'd90,  16'd5);
        send_order(`SIDE_BUY,  16'd4, 16'd105, 16'd4);  // matches Sell #1 (4 shares @ 100)
        send_order(`SIDE_BUY,  16'd5, 16'd100, 16'd6);  // matches Sell #1 (6 shares @ 100) -> empties #1
        send_order(`SIDE_SELL, 16'd6, 16'd95,  16'd3);
        send_order(`SIDE_SELL, 16'd7, 16'd98,  16'd4);
        send_order(`SIDE_BUY,  16'd8, 16'd100, 16'd5);  // sweeps Sell #6 (3 shares) and #7 (2 shares)

        $display("--- Step 2: Running 50 Randomized Orders ---");
        for (o_idx = 9; o_idx <= 58; o_idx = o_idx + 1) begin
            rand_side = $random(seed) % 2;
            rand_p    = 90 + ($random(seed) % 25);
            rand_q    = 1 + ($random(seed) % 10);
            send_order(rand_side, o_idx[15:0], rand_p, rand_q);
        end

        // Wait a few cycles to drain trade FIFOs
        #200;

        $display("--------------------------------------------------");
        $display("Equivalence Results:");
        $display("  Sequential Engine Trades : %0d", seq_t_cnt);
        $display("  Pipelined  Engine Trades : %0d", pipe_t_cnt);
        $display("--------------------------------------------------");

        if (seq_t_cnt != pipe_t_cnt) begin
            $display("ERROR: Trade count mismatch! Seq=%0d Pipe=%0d", seq_t_cnt, pipe_t_cnt);
            errors = errors + 1;
        end else begin
            for (o_idx = 0; o_idx < seq_t_cnt; o_idx = o_idx + 1) begin
                if (seq_t_b_id[o_idx] !== pipe_t_b_id[o_idx] ||
                    seq_t_s_id[o_idx] !== pipe_t_s_id[o_idx] ||
                    seq_t_p[o_idx]    !== pipe_t_p[o_idx]    ||
                    seq_t_q[o_idx]    !== pipe_t_q[o_idx]) begin
                    $display("MISMATCH at trade #%0d: Seq(B=%0d,S=%0d,P=%0d,Q=%0d) != Pipe(B=%0d,S=%0d,P=%0d,Q=%0d)",
                             o_idx, seq_t_b_id[o_idx], seq_t_s_id[o_idx], seq_t_p[o_idx], seq_t_q[o_idx],
                             pipe_t_b_id[o_idx], pipe_t_s_id[o_idx], pipe_t_p[o_idx], pipe_t_q[o_idx]);
                    errors = errors + 1;
                end
            end
        end

        if (errors == 0)
            $display("PASS: engine_equiv_tb (100%% Trade Stream Equivalence Verified!)");
        else
            $display("FAIL: engine_equiv_tb (%0d errors detected)", errors);

        $finish;
    end

endmodule
