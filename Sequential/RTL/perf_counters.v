`include "me_defs.vh"

module perf_counters (
    input  wire              clk,
    input  wire              rst,

    // Pulse when new incoming order arrives (strictly resets latency counter)
    input  wire              rx_valid,

    // Pulses from matcher_seq
    input  wire              order_accepted,   // order popped from FIFO (P0)
    input  wire              order_done,       // order fully processed
    input  wire              trade_accepted,   // one trade emitted

    // Snapshot trigger from order_parser (stats_req)
    input  wire              snapshot,

    // Latency input (per-trade, from matcher)
    input  wire [`CYC_W-1:0] trade_latency_in,
    input  wire              trade_lat_valid,

    // Hardware cycle / latency counter (strictly reset on rx_valid)
    output wire [`CYC_W-1:0] cycle_cnt,

    // Snapped counters (stable while STATS packet is serialised)
    output reg  [31:0]       snap_orders,
    output reg  [31:0]       snap_trades,
    output reg  [31:0]       snap_active,

    // Live counters (debug only)
    output wire [31:0]       live_orders,
    output wire [31:0]       live_trades,

    // Extra statistics (not in STATS packet)
    output reg  [31:0]       max_latency,
    output reg  [31:0]       total_latency
);

    // Hardware cycle / latency counter
    reg [`CYC_W-1:0] cycle_cnt_r;
    assign cycle_cnt = cycle_cnt_r;

    // Live counters
    reg [31:0] orders_r;
    reg [31:0] trades_r;
    assign live_orders = orders_r;
    assign live_trades = trades_r;

    // active_cycles: clocks between first order_accepted and latest order_done.
    reg [31:0] active_cycles_r;
    reg        active_running;

    // Sequential logic
    always @(posedge clk) begin
        if (rst) begin
            cycle_cnt_r    <= {`CYC_W{1'b0}};
            orders_r       <= 32'd0;
            trades_r       <= 32'd0;
            active_cycles_r<= 32'd0;
            active_running <= 1'b0;
            snap_orders    <= 32'd0;
            snap_trades    <= 32'd0;
            snap_active    <= 32'd0;
            max_latency    <= 32'd0;
            total_latency  <= 32'd0;
        end else begin
            // Latency counter strictly resets to 0 when rx_valid pulses high
            // for a new incoming order; increments otherwise.
            if (rx_valid == 1'b1) begin
                cycle_cnt_r <= {`CYC_W{1'b0}};
            end else begin
                cycle_cnt_r <= cycle_cnt_r + 1'b1;
            end

            // orders_processed: increment on each completed order
            if (order_done) begin
                orders_r <= orders_r + 32'd1;
            end

            // trades_executed: increment on each emitted trade
            if (trade_accepted) begin
                trades_r <= trades_r + 32'd1;
            end

            // active_cycles: start counting on first order_accepted
            if (order_accepted && !active_running) begin
                active_running  <= 1'b1;
                active_cycles_r <= 32'd1;
            end else if (active_running) begin
                active_cycles_r <= active_cycles_r + 32'd1;
            end

            // Latency statistics
            if (trade_lat_valid) begin
                if (trade_latency_in[`CYC_W-1:0] > max_latency[`CYC_W-1:0]) begin
                    max_latency <= trade_latency_in[31:0];
                end
                total_latency <= total_latency + trade_latency_in[31:0];
            end

            // Snapshot: latch live counters on snapshot trigger pulse
            if (snapshot) begin
                snap_orders <= orders_r;
                snap_trades <= trades_r;
                snap_active <= active_cycles_r;
            end
        end
    end


endmodule
