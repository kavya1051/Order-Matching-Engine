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

// 8.  Matcher (drives order_book, exec_commit, trade_output)   
    wire              trade_valid;
    wire              trade_ready;
    wire [`ID_W-1:0]  trade_buy_id;
    wire [`ID_W-1:0]  trade_sell_id;
    wire [`PRICE_W-1:0] trade_price;
    wire [`QTY_W-1:0] trade_qty;
    wire [15:0]       trade_latency;
    wire              matcher_order_accepted;
    wire              matcher_order_done;
    wire              matcher_trade_accepted;
    wire              matcher_err_valid;
    wire [3:0]        matcher_err_code;
    wire [`ID_W-1:0]  matcher_err_id;
    wire              matcher_busy;

    // Matcher also drives exec_commit inputs (latched inside matcher_seq)
    // These wires carry the values from matcher's internal latched state
    // out to exec_commit.  matcher_seq exposes them via its output ports.
    wire              m_ec_inc_side;
    wire [`ID_W-1:0]  m_ec_inc_id;
    wire [`QTY_W-1:0] m_ec_inc_remaining;
    wire [`BIDX_W-1:0] m_ec_res_idx;
    wire [`ID_W-1:0]  m_ec_res_id;
    wire [`PRICE_W-1:0] m_ec_res_price;
    wire [`QTY_W-1:0] m_ec_res_qty;

    matcher_seq u_matcher_seq (
        .clk             (clk),
        .rst             (rst),
        .cycle_cnt       (cycle_cnt),
        // FIFO
        .fifo_empty      (fifo_empty),
        .fifo_rd_en      (fifo_rd_en),
        .fifo_rd_data    (fifo_rd_data),
        // Order book command
        .ob_cmd_valid    (ob_cmd_valid),
        .ob_cmd_ready    (ob_cmd_ready),
        .ob_cmd_op       (ob_cmd_op),
        .ob_cmd_side     (ob_cmd_side),
        .ob_cmd_idx      (ob_cmd_idx),
        .ob_cmd_id       (ob_cmd_id),
        .ob_cmd_price    (ob_cmd_price),
        .ob_cmd_qty      (ob_cmd_qty),
        // Order book response
        .ob_rsp_valid    (ob_rsp_valid),
        .ob_rsp_found    (ob_rsp_found),
        .ob_rsp_full     (ob_rsp_full),
        .ob_rsp_idx      (ob_rsp_idx),
        .ob_rsp_id       (ob_rsp_id),
        .ob_rsp_price    (ob_rsp_price),
        .ob_rsp_qty      (ob_rsp_qty),
        // exec_commit
        .ec_start        (ec_start),
        .ec_done         (ec_done),
        .ec_trade_qty    (ec_trade_qty),
        .ec_new_inc_rem  (ec_new_inc_rem),
        .ec_trade_buy_id (ec_trade_buy_id),
        .ec_trade_sell_id(ec_trade_sell_id),
        .ec_trade_price  (ec_trade_price),
        .ec_upd_idx      (ec_upd_idx),
        .ec_upd_qty      (ec_upd_qty),
        // Trade output
        .trade_valid     (trade_valid),
        .trade_ready     (trade_ready),
        .trade_buy_id    (trade_buy_id),
        .trade_sell_id   (trade_sell_id),
        .trade_price     (trade_price),
        .trade_qty       (trade_qty),
        .trade_latency   (trade_latency),
        // Control
        .order_accepted  (matcher_order_accepted),
        .order_done      (matcher_order_done),
        .trade_accepted  (matcher_trade_accepted),
        .err_valid       (matcher_err_valid),
        .err_code        (matcher_err_code),
        .err_id          (matcher_err_id),
        .busy            (matcher_busy)
    );

    // Connect exec_commit inputs from matcher outputs
    // Note: matcher_seq directly drives ec_start and reads ec_done,ec_trade_qty etc.
    // The data inputs to exec_commit come from matcher's internal registers.
    // We use the ob_rsp_* outputs (latched in order_book) since matcher reads
    // them in S_P2_EXEC. We tie these directly here so exec_commit receives
    // the same values as matcher.
    assign ec_inc_side     = u_matcher_seq.inc_side_r;
    assign ec_inc_id       = u_matcher_seq.inc_id_r;
    assign ec_inc_remaining= u_matcher_seq.inc_remaining_r;
    assign ec_res_idx      = ob_rsp_idx;
    assign ec_res_id       = ob_rsp_id;
    assign ec_res_price    = ob_rsp_price;
    assign ec_res_qty      = ob_rsp_qty;

    // perf_counters connections
    assign perf_order_accepted  = matcher_order_accepted;
    assign perf_order_done      = matcher_order_done;
    assign perf_trade_accepted  = matcher_trade_accepted;
    assign perf_trade_latency_in= {{(`CYC_W-16){1'b0}}, trade_latency};
    assign perf_trade_lat_valid = matcher_trade_accepted;
          
    // 9.  Error source merging (parser > FIFO overflow > matcher)
    wire merged_err_valid;
    wire [3:0] merged_err_code;
    wire [`ID_W-1:0] merged_err_id;

    assign merged_err_valid = parser_err_valid  | fifo_overflow    | matcher_err_valid;
    assign merged_err_code  = parser_err_valid  ? parser_err_code  :
                              fifo_overflow      ? `ERR_FIFO_OVERFLOW :
                                                   matcher_err_code;
    assign merged_err_id    = parser_err_valid  ? parser_err_id    :
                              fifo_overflow      ? order_id          :
                                                   matcher_err_id;

   // 10. Trade output
    wire tx_valid_w;
    wire [7:0] tx_data_w;
    wire tx_ready_w;

    trade_output u_trade_output (
        .clk          (clk),
        .rst          (rst),
        .trade_valid  (trade_valid),
        .trade_ready  (trade_ready),
        .trade_buy_id (trade_buy_id),
        .trade_sell_id(trade_sell_id),
        .trade_price  (trade_price),
        .trade_qty    (trade_qty),
        .trade_latency(trade_latency),
        .err_valid    (merged_err_valid),
        .err_code     (merged_err_code[3:0]),
        .err_id       (merged_err_id),
        .stats_req    (stats_req),
        .snap_orders  (snap_orders),
        .snap_trades  (snap_trades),
        .snap_active  (snap_active),
        .tx_valid     (tx_valid_w),
        .tx_data      (tx_data_w),
        .tx_ready     (tx_ready_w)
    );
  
  // 11. UART TX  
    uart_tx u_uart_tx (
        .clk     (clk),
        .rst     (rst),
        .tx_valid(tx_valid_w),
        .tx_data (tx_data_w),
        .tx_ready(tx_ready_w),
        .tx      (uart_tx_pin)
    );

    // 12. LED indicators
    // [7] heartbeat: ~6 Hz toggle at 100 MHz (bit 23 of cycle_cnt)
    // [6] UART RX sticky
    // [5] UART TX sticky
    // [4] error sticky
    // [3] buy book non-empty
    // [2] sell book non-empty
    // [1] matcher busy
    // [0] FIFO non-empty

    reg led_rx_sticky;
    reg led_tx_sticky;
    reg led_err_sticky;

    always @(posedge clk) begin
        if (rst) begin
            led_rx_sticky  <= 1'b0;
            led_tx_sticky  <= 1'b0;
            led_err_sticky <= 1'b0;
        end else begin
            if (rx_byte_valid)    led_rx_sticky  <= 1'b1;
            if (tx_valid_w && tx_ready_w) led_tx_sticky  <= 1'b1;
            if (merged_err_valid) led_err_sticky <= 1'b1;
        end
    end

    assign led[7] = cycle_cnt[23];
    assign led[6] = led_rx_sticky;
    assign led[5] = led_tx_sticky;
    assign led[4] = led_err_sticky;
    assign led[3] = !buy_empty;
    assign led[2] = !sell_empty;
    assign led[1] = matcher_busy;
    assign led[0] = !fifo_empty;

endmodule