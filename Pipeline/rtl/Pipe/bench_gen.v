`timescale 1ns / 1ps
`include "me_defs.vh"

module bench_gen #(
    parameter ID_W      = 16,
    parameter PRICE_W   = 16,
    parameter QTY_W     = 16,
    parameter TS_W      = 16,
    parameter CYC_W     = 32,
    parameter MID_PRICE = 16'd100
) (
    input  wire                 clk,
    input  wire                 rst,
    input  wire [CYC_W-1:0]     cycle_cnt,

    // Benchmark control from order_parser
    input  wire                 start,
    input  wire [15:0]          count,
    input  wire [15:0]          seed,
    input  wire [15:0]          span,

    // Input FIFO write interface
    input  wire                 fifo_full,
    output reg                  fifo_wr_en,
    output reg                  ord_side,
    output reg  [ID_W-1:0]      ord_id,
    output reg  [PRICE_W-1:0]   ord_price,
    output reg  [QTY_W-1:0]     ord_qty,
    output reg  [TS_W-1:0]      ord_ts,
    output reg  [CYC_W-1:0]     ord_arrival_cycle,

    // Engine status input
    input  wire                 engine_busy,
    input  wire                 fifo_empty,

    // Benchmark status and completion trigger
    output reg                  bench_running,
    output reg                  bench_done_stats_req
);

// States
    localparam S_IDLE        = 2'd0;
    localparam S_INJECT      = 2'd1;
    localparam S_WAIT_DRAIN  = 2'd2;
    localparam S_DONE_PULSE  = 2'd3;

    reg [1:0]  state;
    reg [15:0] lfsr;
    reg [15:0] total_orders;
    reg [15:0] injected_count;
    reg [15:0] current_span;
    reg [3:0]  idle_wait_cnt;

    // 16-bit Fibonacci LFSR taps: x^16 + x^14 + x^13 + x^11 + 1
    wire feedback = lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10];
    wire [15:0] lfsr_next = {lfsr[14:0], feedback};

    // Combinational field calculation from LFSR
    wire        calc_side  = lfsr[0];
    wire [15:0] calc_qty   = {12'd0, lfsr[4:1]} + 16'd1; // 1..16
    wire [15:0] price_offset = {13'd0, lfsr[7:5]};
    wire [15:0] calc_price = (current_span == 0) ? MID_PRICE : (MID_PRICE - current_span + price_offset);

    always @(posedge clk) begin
        if (rst) begin
            state                <= S_IDLE;
            lfsr                 <= 16'hACE1;
            total_orders         <= 16'd0;
            injected_count       <= 16'd0;
            current_span         <= 16'd0;
            idle_wait_cnt        <= 4'd0;
            fifo_wr_en           <= 1'b0;
            ord_side             <= 1'b0;
            ord_id               <= {ID_W{1'b0}};
            ord_price            <= {PRICE_W{1'b0}};
            ord_qty              <= {QTY_W{1'b0}};
            ord_ts               <= {TS_W{1'b0}};
            ord_arrival_cycle    <= {CYC_W{1'b0}};
            bench_running        <= 1'b0;
            bench_done_stats_req <= 1'b0;
        end else begin
            bench_done_stats_req <= 1'b0;

            case (state)
                S_IDLE: begin
                    fifo_wr_en <= 1'b0;
                    if (start) begin
                        total_orders   <= count;
                        injected_count <= 16'd0;
                        current_span   <= span;
                        lfsr           <= (seed == 16'd0) ? 16'hACE1 : seed;
                        bench_running  <= 1'b1;
                        state          <= S_INJECT;
                    end else begin
                        bench_running  <= 1'b0;
                    end
                end

                S_INJECT: begin
                    if (!fifo_full && (injected_count < total_orders)) begin
                        fifo_wr_en        <= 1'b1;
                        ord_side          <= calc_side;
                        ord_id            <= injected_count + 16'd1;
                        ord_price         <= (calc_price == 0) ? 16'd1 : calc_price;
                        ord_qty           <= calc_qty;
                        ord_ts            <= 16'd0;
                        ord_arrival_cycle <= cycle_cnt;
                        lfsr              <= lfsr_next;
                        injected_count    <= injected_count + 16'd1;

                        if (injected_count + 16'd1 == total_orders) begin
                            state <= S_WAIT_DRAIN;
                        end
                    end else begin
                        fifo_wr_en <= 1'b0;
                    end
                end

                S_WAIT_DRAIN: begin
                    fifo_wr_en <= 1'b0;
                    // Wait until FIFO is completely empty and matching engine is idle for at least 8 cycles
                    if (fifo_empty && !engine_busy) begin
                        if (idle_wait_cnt == 4'd8) begin
                            idle_wait_cnt        <= 4'd0;
                            bench_done_stats_req <= 1'b1;
                            bench_running        <= 1'b0;
                            state                <= S_IDLE;
                        end else begin
                            idle_wait_cnt <= idle_wait_cnt + 1'b1;
                        end
                    end else begin
                        idle_wait_cnt <= 4'd0;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule