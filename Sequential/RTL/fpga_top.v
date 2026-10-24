`include "me_defs.vh"

module fpga_top (
    input  wire       clk,
    input  wire       btn_rst_n,
    input  wire       uart_rx_pin,
    output wire       uart_tx_pin,
    output wire [7:0] led
);

    // 1.  Reset synchroniser
    // Global active-high synchronous reset buffered onto clock network
    (* buffer_type = "bufg" *) wire rst;

    reset_sync u_reset_sync (
        .clk      (clk),
        .btn_rst_n(btn_rst_n),
        .rst      (rst)
    );

 // 2.  UART RX  
    wire       rx_byte_valid;
    wire [7:0] rx_byte_data;
    wire       rx_frame_err;

    uart_rx u_uart_rx (
        .clk      (clk),
        .rst      (rst),
        .rx       (uart_rx_pin),
        .data     (rx_byte_data),
        .valid    (rx_byte_valid),
        .frame_err(rx_frame_err)
    );

    // 3.  Performance counters (provides cycle_cnt for stamping) 
    wire              order_valid;
    wire [`CYC_W-1:0] cycle_cnt;
    wire              perf_order_accepted;
    wire              perf_order_done;
    wire              perf_trade_accepted;
    wire              perf_snapshot;
    wire [`CYC_W-1:0] perf_trade_latency_in;
    wire              perf_trade_lat_valid;
    wire [31:0]       snap_orders;
    wire [31:0]       snap_trades;
    wire [31:0]       snap_active;

    perf_counters u_perf_counters (
        .clk             (clk),
        .rst             (rst),
        .rx_valid        (order_valid),
        .order_accepted  (perf_order_accepted),
        .order_done      (perf_order_done),
        .trade_accepted  (perf_trade_accepted),
        .snapshot        (perf_snapshot),
        .trade_latency_in(perf_trade_latency_in),
        .trade_lat_valid (perf_trade_lat_valid),
        .cycle_cnt       (cycle_cnt),
        .snap_orders     (snap_orders),
        .snap_trades     (snap_trades),
        .snap_active     (snap_active),
        .live_orders     (),
        .live_trades     (),
        .max_latency     (),
        .total_latency   ()
    );
  
endmodule