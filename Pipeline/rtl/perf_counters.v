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

    // FIFO & Error tracking inputs
    input  wire [15:0]       fifo_count,
    input  wire              fifo_overflow,
    input  wire              dropped_err_pulse,
    input  wire              clear_counters,

    // Hardware cycle / latency counter (strictly reset on rx_valid)
    output wire [`CYC_W-1:0] cycle_cnt,

    // Snapped counters for STATS packet (0x66)
    output reg  [31:0]       snap_orders,
    output reg  [31:0]       snap_trades,
    output reg  [31:0]       snap_active,

    // Snapped counters for STATS_EXT packet (0x67)
    output reg  [15:0]       snap_min_latency,
    output reg  [15:0]       snap_max_latency,
    output reg  [31:0]       snap_sum_latency,
    output reg  [15:0]       snap_fifo_hwm,
    output reg  [15:0]       snap_overflow_cnt,
    output reg  [15:0]       snap_dropped_errors,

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

    // Extended counters (live)
    reg [15:0] min_latency_r;
    reg [15:0] max_latency_r;
    reg [31:0] sum_latency_r;
    reg [15:0] fifo_hwm_r;
    reg [15:0] overflow_cnt_r;
    reg [15:0] dropped_errors_r;

    // Sequential logic
    always @(posedge clk) begin
        if (rst || clear_counters) begin
            cycle_cnt_r         <= {`CYC_W{1'b0}};
            orders_r            <= 32'd0;
            trades_r            <= 32'd0;
            active_cycles_r     <= 32'd0;
            active_running      <= 1'b0;
            snap_orders         <= 32'd0;
            snap_trades         <= 32'd0;
            snap_active         <= 32'd0;
            max_latency         <= 32'd0;
            total_latency       <= 32'd0;
            min_latency_r       <= 16'hFFFF;
            max_latency_r       <= 16'd0;
            sum_latency_r       <= 32'd0;
            fifo_hwm_r          <= 16'd0;
            overflow_cnt_r      <= 16'd0;
            dropped_errors_r    <= 16'd0;
            snap_min_latency    <= 16'd0;
            snap_max_latency    <= 16'd0;
            snap_sum_latency    <= 32'd0;
            snap_fifo_hwm       <= 16'd0;
            snap_overflow_cnt   <= 16'd0;
            snap_dropped_errors <= 16'd0;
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

            // FIFO High-Water Mark tracking
            if (fifo_count > fifo_hwm_r) begin
                fifo_hwm_r <= fifo_count;
            end

            // FIFO overflow count
            if (fifo_overflow) begin
                overflow_cnt_r <= overflow_cnt_r + 16'd1;
            end

            // Dropped error count
            if (dropped_err_pulse) begin
                dropped_errors_r <= dropped_errors_r + 16'd1;
            end

            // Latency statistics
            if (trade_lat_valid) begin
                if (trade_latency_in[15:0] < min_latency_r) begin
                    min_latency_r <= trade_latency_in[15:0];
                end
                if (trade_latency_in[15:0] > max_latency_r) begin
                    max_latency_r <= trade_latency_in[15:0];
                end
                sum_latency_r <= sum_latency_r + trade_latency_in[31:0];

                if (trade_latency_in[`CYC_W-1:0] > max_latency[`CYC_W-1:0]) begin
                    max_latency <= trade_latency_in[31:0];
                end
                total_latency <= total_latency + trade_latency_in[31:0];
            end

            // Snapshot: latch live counters on snapshot trigger pulse
            if (snapshot) begin
                snap_orders         <= orders_r;
                snap_trades         <= trades_r;
                snap_active         <= active_cycles_r;
                snap_min_latency    <= (min_latency_r == 16'hFFFF) ? 16'd0 : min_latency_r;
                snap_max_latency    <= max_latency_r;
                snap_sum_latency    <= sum_latency_r;
                snap_fifo_hwm       <= fifo_hwm_r;
                snap_overflow_cnt   <= overflow_cnt_r;
                snap_dropped_errors <= dropped_errors_r;
            end
        end
    end

endmodule
