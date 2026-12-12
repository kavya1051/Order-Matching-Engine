// =============================================================================
// File        : engine_pipe_tb.v
// Project     : FPGA Order Matching Engine — Verification
// Purpose     : Unit testbench for engine_pipe wrapper.
//               Verifies common engine interface with pipelined matcher and trade FIFO.
// =============================================================================

`timescale 1ns / 1ps
`include "me_defs.vh"

module engine_pipe_tb;

    parameter ID_W       = 16;
    parameter PRICE_W    = 16;
    parameter QTY_W      = 16;
    parameter TS_W       = 16;
    parameter CYC_W      = 32;
    parameter BOOK_DEPTH = 256;
    parameter BIDX_W     = 8;

    reg                 clk;
    reg                 rst;
    reg  [CYC_W-1:0]    cycle_cnt;

    reg                 ord_valid;
    wire                ord_ready;
    reg                 ord_side;
    reg  [ID_W-1:0]     ord_id;
    reg  [PRICE_W-1:0]  ord_price;
    reg  [QTY_W-1:0]    ord_qty;
    reg  [TS_W-1:0]     ord_ts;
    reg  [CYC_W-1:0]    ord_arr;

    reg                 trade_ready;
    wire                trade_valid;
    wire [ID_W-1:0]     trade_buy_id;
    wire [ID_W-1:0]     trade_sell_id;
    wire [PRICE_W-1:0]  trade_price;
    wire [QTY_W-1:0]    trade_qty;
    wire [15:0]         trade_latency;
    wire                order_done;

    engine_pipe #(
        .ID_W            (ID_W),
        .PRICE_W         (PRICE_W),
        .QTY_W           (QTY_W),
        .TS_W            (TS_W),
        .CYC_W           (CYC_W),
        .BOOK_DEPTH      (BOOK_DEPTH),
        .BIDX_W          (BIDX_W),
        .TRADE_FIFO_DEPTH(64),
        .FORWARDING      (1)
    ) u_dut (
        .clk              (clk),
        .rst              (rst),
        .cycle_cnt        (cycle_cnt),
        .ord_valid        (ord_valid),
        .ord_ready        (ord_ready),
        .ord_side         (ord_side),
        .ord_id           (ord_id),
        .ord_price        (ord_price),
        .ord_qty          (ord_qty),
        .ord_ts           (ord_ts),
        .ord_arrival_cycle(ord_arr),
        .trade_ready      (trade_ready),
        .trade_valid      (trade_valid),
        .trade_buy_id     (trade_buy_id),
        .trade_sell_id    (trade_sell_id),
        .trade_price      (trade_price),
        .trade_qty        (trade_qty),
        .trade_latency    (trade_latency),
        .order_accepted   (),
        .order_done       (order_done),
        .trade_accepted   (),
        .err_valid        (),
        .err_code         (),
        .err_id           (),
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

    integer errors = 0;

    task check(input condition, input [255:0] msg);
        if (!condition) begin
            $display("ERROR at time %0t: %0s", $time, msg);
            errors = errors + 1;
        end
    endtask

    task send_order(input side, input [15:0] id, input [15:0] price, input [15:0] qty);
        begin
            @(posedge clk);
            ord_valid <= 1'b1;
            ord_side  <= side;
            ord_id    <= id;
            ord_price <= price;
            ord_qty   <= qty;
            ord_ts    <= 16'd0;
            ord_arr   <= cycle_cnt;
            wait(ord_ready == 1'b1);
            @(posedge clk);
            ord_valid <= 1'b0;
            wait(order_done == 1'b1);
            @(posedge clk);
            #1;
        end
    endtask

    reg                 lat_trade_valid;
    reg [ID_W-1:0]      lat_b_id;
    reg [ID_W-1:0]      lat_s_id;
    reg [PRICE_W-1:0]   lat_p;
    reg [QTY_W-1:0]     lat_q;

    always @(posedge clk) begin
        if (rst) begin
            lat_trade_valid <= 1'b0;
            lat_b_id        <= 0;
            lat_s_id        <= 0;
            lat_p           <= 0;
            lat_q           <= 0;
        end else if (trade_valid && trade_ready) begin
            lat_trade_valid <= 1'b1;
            lat_b_id        <= trade_buy_id;
            lat_s_id        <= trade_sell_id;
            lat_p           <= trade_price;
            lat_q           <= trade_qty;
        end
    end

    initial begin
        clk = 0;
        rst = 1;
        cycle_cnt = 0;
        ord_valid = 0;
        trade_ready = 1;

        #40;
        @(posedge clk);
        rst <= 0;
        @(posedge clk);

        // Test 1: Insert Sell #1 @ 100, Qty 10
        send_order(`SIDE_SELL, 16'd1, 16'd100, 16'd10);

        // Test 2: Crossing Buy #2 @ 100, Qty 6 -> trade of 6 @ 100
        send_order(`SIDE_BUY, 16'd2, 16'd100, 16'd6);
        wait(trade_valid == 1'b1);
        @(posedge clk);
        #1;

        check(lat_trade_valid == 1'b1 && lat_b_id == 2 && lat_s_id == 1 &&
              lat_p == 100 && lat_q == 6,
              "Trade executed correctly through engine_pipe wrapper");

        #50;
        if (errors == 0)
            $display("PASS: engine_pipe_tb (All assertions passed!)");
        else
            $display("FAIL: engine_pipe_tb (%0d errors detected)", errors);

        $finish;
    end

endmodule
