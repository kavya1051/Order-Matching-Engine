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

  // 4.  Order parser  
    wire              order_side;
    wire [`ID_W-1:0]  order_id;
    wire [`PRICE_W-1:0] order_price;
    wire [`QTY_W-1:0]  order_qty;
    wire [`TS_W-1:0]   order_ts;
    wire [`CYC_W-1:0]  order_arrival;
    wire              stats_req;
    wire              parser_err_valid;
    wire [3:0]        parser_err_code;
    wire [`ID_W-1:0]  parser_err_id;

    order_parser u_order_parser (
        .clk          (clk),
        .rst          (rst),
        .byte_valid   (rx_byte_valid),
        .byte_data    (rx_byte_data),
        .arrival_cycle(cycle_cnt),
        .order_valid  (order_valid),
        .order_side   (order_side),
        .order_id     (order_id),
        .order_price  (order_price),
        .order_qty    (order_qty),
        .order_ts     (order_ts),
        .order_arrival(order_arrival),
        .stats_req    (stats_req),
        .err_valid    (parser_err_valid),
        .err_code     (parser_err_code),
        .err_id       (parser_err_id)
    );

    // stats_req -> snapshot
    assign perf_snapshot = stats_req;

    // 5.  Input FIFO 
    wire [`FIFO_RECORD_W-1:0] fifo_wr_data;
    wire                      fifo_full;
    wire                      fifo_overflow;
    wire                      fifo_rd_en;
    wire [`FIFO_RECORD_W-1:0] fifo_rd_data;
    wire                      fifo_empty;

    // Pack the FIFO record
    assign fifo_wr_data = {order_arrival, order_ts, order_qty,
                           order_price, order_id, order_side};

    sync_fifo #(
        .WIDTH (`FIFO_RECORD_W),
        .DEPTH (`FIFO_DEPTH),
        .ADDR_W(4)
    ) u_sync_fifo (
        .clk     (clk),
        .rst     (rst),
        .wr_en   (order_valid),
        .wr_data (fifo_wr_data),
        .full    (fifo_full),
        .rd_en   (fifo_rd_en),
        .rd_data (fifo_rd_data),
        .empty   (fifo_empty),
        .count   (),
        .overflow(fifo_overflow)
    );
      
endmodule