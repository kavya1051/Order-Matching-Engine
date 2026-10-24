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
      
    // 6.  Order book  
    wire              ob_cmd_valid;
    wire              ob_cmd_ready;
    wire [1:0]        ob_cmd_op;
    wire              ob_cmd_side;
    wire [`BIDX_W-1:0] ob_cmd_idx;
    wire [`ID_W-1:0]  ob_cmd_id;
    wire [`PRICE_W-1:0] ob_cmd_price;
    wire [`QTY_W-1:0] ob_cmd_qty;
    wire              ob_rsp_valid;
    wire              ob_rsp_found;
    wire              ob_rsp_full;
    wire [`BIDX_W-1:0] ob_rsp_idx;
    wire [`ID_W-1:0]  ob_rsp_id;
    wire [`PRICE_W-1:0] ob_rsp_price;
    wire [`QTY_W-1:0] ob_rsp_qty;
    wire [`BIDX_W:0]  buy_count;
    wire [`BIDX_W:0]  sell_count;
    wire              buy_empty;
    wire              sell_empty;
    wire              buy_full;
    wire              sell_full;

    order_book u_order_book (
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

  // 7.  exec_commit
    wire              ec_start;
    wire              ec_done;
    wire [`QTY_W-1:0] ec_trade_qty;
    wire [`QTY_W-1:0] ec_new_inc_rem;
    wire [`ID_W-1:0]  ec_trade_buy_id;
    wire [`ID_W-1:0]  ec_trade_sell_id;
    wire [`PRICE_W-1:0] ec_trade_price;
    wire [`BIDX_W-1:0] ec_upd_idx;
    wire [`QTY_W-1:0] ec_upd_qty;

    // exec_commit inputs driven by matcher (via wires below)
    wire              ec_inc_side;
    wire [`ID_W-1:0]  ec_inc_id;
    wire [`QTY_W-1:0] ec_inc_remaining;
    wire [`BIDX_W-1:0] ec_res_idx;
    wire [`ID_W-1:0]  ec_res_id;
    wire [`PRICE_W-1:0] ec_res_price;
    wire [`QTY_W-1:0] ec_res_qty;

    exec_commit u_exec_commit (
        .clk              (clk),
        .rst              (rst),
        .start            (ec_start),
        .inc_side         (ec_inc_side),
        .inc_id           (ec_inc_id),
        .inc_remaining    (ec_inc_remaining),
        .res_idx          (ec_res_idx),
        .res_id           (ec_res_id),
        .res_price        (ec_res_price),
        .res_qty          (ec_res_qty),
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
        
endmodule