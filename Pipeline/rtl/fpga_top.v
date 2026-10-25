`timescale 1ns / 1ps
`include "me_defs.vh"

module fpga_top #(
    parameter ENGINE_SEL         = 1,     // 0 = Sequential, 1 = Pipelined
    parameter FORWARDING         = 1,     // 1 = with forwarding, 0 = stall
    parameter FIFO_DEPTH         = 256,   // continuous stream buffer
    parameter FIFO_ADDR_W        = 8,     // ceil(log2(256))
    parameter TRADE_FIFO_DEPTH   = 64,    // trade decoupling FIFO
    parameter BOOK_DEPTH         = `BOOK_DEPTH,   // 16 orders per side
    parameter BIDX_W             = `BIDX_W,       // 4 bits
    parameter BTN_RST_ACTIVE_LOW = 1      // 1 = active-low, 0 = active-high
) (
    input  wire       clk,
    input  wire       btn_rst_n,
    input  wire       uart_rx_pin,
    output wire       uart_tx_pin,
    output wire [7:0] led
);

    // 1.  Reset Synchroniser
    wire btn_rst_n_int = BTN_RST_ACTIVE_LOW ? btn_rst_n : ~btn_rst_n;
    (* buffer_type = "bufg" *) wire rst;

    reset_sync u_reset_sync (
        .clk      (clk),
        .btn_rst_n(btn_rst_n_int),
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

    // 3.  Performance Counters    
    wire [`CYC_W-1:0] cycle_cnt;
    wire              perf_order_accepted;
    wire              perf_order_done;
    wire              perf_trade_accepted;
    wire              perf_snapshot;
    wire [31:0]       snap_orders;
    wire [31:0]       snap_trades;
    wire [31:0]       snap_active;
    wire [15:0]       snap_min_latency;
    wire [15:0]       snap_max_latency;
    wire [31:0]       snap_sum_latency;
    wire [15:0]       snap_fifo_hwm;
    wire [15:0]       snap_overflow_cnt;
    wire [15:0]       snap_dropped_errors;

    wire [FIFO_ADDR_W:0] fifo_count;
    wire                 fifo_overflow;
    wire                 dropped_err_pulse;
    wire                 bench_start;
    wire [15:0]          bench_count;
    wire [15:0]          bench_seed;
    wire [15:0]          bench_span;
    wire                 bench_running;
    wire                 bench_done_stats_req;

    // Latency input from active engine
    wire [15:0]       engine_trade_latency;
    wire              engine_trade_lat_valid;

    perf_counters u_perf_counters (
        .clk                (clk),
        .rst                (rst),
        .rx_valid           (rx_byte_valid),
        .order_accepted     (perf_order_accepted),
        .order_done         (perf_order_done),
        .trade_accepted     (perf_trade_accepted),
        .snapshot           (perf_snapshot),
        .trade_latency_in   ({{(`CYC_W-16){1'b0}}, engine_trade_latency}),
        .trade_lat_valid    (engine_trade_lat_valid),
        .fifo_count         ({{16-(FIFO_ADDR_W+1){1'b0}}, fifo_count}),
        .fifo_overflow      (fifo_overflow),
        .dropped_err_pulse  (dropped_err_pulse),
        .clear_counters     (bench_start),
        .cycle_cnt          (cycle_cnt),
        .snap_orders        (snap_orders),
        .snap_trades        (snap_trades),
        .snap_active        (snap_active),
        .snap_min_latency   (snap_min_latency),
        .snap_max_latency   (snap_max_latency),
        .snap_sum_latency   (snap_sum_latency),
        .snap_fifo_hwm      (snap_fifo_hwm),
        .snap_overflow_cnt  (snap_overflow_cnt),
        .snap_dropped_errors(snap_dropped_errors),
        .live_orders        (),
        .live_trades        (),
        .max_latency        (),
        .total_latency      ()
    );
     
    // 4.  Order Parser 
    wire              parser_order_valid;
    wire              parser_order_side;
    wire [`ID_W-1:0]  parser_order_id;
    wire [`PRICE_W-1:0] parser_order_price;
    wire [`QTY_W-1:0] parser_order_qty;
    wire [`TS_W-1:0]  parser_order_ts;
    wire [`CYC_W-1:0] parser_order_arrival;
    wire              parser_stats_req;
    wire              parser_err_valid;
    wire [3:0]        parser_err_code;
    wire [`ID_W-1:0]  parser_err_id;

    order_parser u_order_parser (
        .clk          (clk),
        .rst          (rst),
        .byte_valid   (rx_byte_valid),
        .byte_data    (rx_byte_data),
        .arrival_cycle(cycle_cnt),
        .order_valid  (parser_order_valid),
        .order_side   (parser_order_side),
        .order_id     (parser_order_id),
        .order_price  (parser_order_price),
        .order_qty    (parser_order_qty),
        .order_ts     (parser_order_ts),
        .order_arrival(parser_order_arrival),
        .stats_req    (parser_stats_req),
        .bench_start  (bench_start),
        .bench_count  (bench_count),
        .bench_seed   (bench_seed),
        .bench_span   (bench_span),
        .err_valid    (parser_err_valid),
        .err_code     (parser_err_code),
        .err_id       (parser_err_id)
    );

    assign perf_snapshot = parser_stats_req | bench_done_stats_req;
     
    // 5.  On-Chip Benchmark Generator (bench_gen)  
    wire              bench_wr_en;
    wire              bench_side;
    wire [`ID_W-1:0]  bench_id;
    wire [`PRICE_W-1:0] bench_price;
    wire [`QTY_W-1:0] bench_qty;
    wire [`TS_W-1:0]  bench_ts;
    wire [`CYC_W-1:0] bench_arrival;
    wire              engine_busy;
    wire              fifo_empty;
    wire              fifo_full;

    bench_gen #(
        .ID_W     (`ID_W),
        .PRICE_W  (`PRICE_W),
        .QTY_W    (`QTY_W),
        .TS_W     (`TS_W),
        .CYC_W    (`CYC_W),
        .MID_PRICE(16'd100)
    ) u_bench_gen (
        .clk                 (clk),
        .rst                 (rst),
        .cycle_cnt           (cycle_cnt),
        .start               (bench_start),
        .count               (bench_count),
        .seed                (bench_seed),
        .span                (bench_span),
        .fifo_full           (fifo_full),
        .fifo_wr_en          (bench_wr_en),
        .ord_side            (bench_side),
        .ord_id              (bench_id),
        .ord_price           (bench_price),
        .ord_qty             (bench_qty),
        .ord_ts              (bench_ts),
        .ord_arrival_cycle   (bench_arrival),
        .engine_busy         (engine_busy),
        .fifo_empty          (fifo_empty),
        .bench_running       (bench_running),
        .bench_done_stats_req(bench_done_stats_req)
    );
    
    // 6.  Input FIFO Order MUX   
    wire                      fifo_wr_en;
    wire [`FIFO_RECORD_W-1:0] fifo_wr_data;

    assign fifo_wr_en   = bench_running ? bench_wr_en : parser_order_valid;
    assign fifo_wr_data = bench_running ?
        {bench_arrival, bench_ts, bench_qty, bench_price, bench_id, bench_side} :
        {parser_order_arrival, parser_order_ts, parser_order_qty, parser_order_price, parser_order_id, parser_order_side};

    wire                      fifo_rd_en;
    wire [`FIFO_RECORD_W-1:0] fifo_rd_data;

    sync_fifo #(
        .WIDTH (`FIFO_RECORD_W),
        .DEPTH (FIFO_DEPTH),
        .ADDR_W(FIFO_ADDR_W)
    ) u_sync_fifo (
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

    // Unpack FIFO record for engine input
    wire                      ord_valid = !fifo_empty;
    wire                      ord_side  = fifo_rd_data[`FR_SIDE_BIT];
    wire [`ID_W-1:0]          ord_id    = fifo_rd_data[`FR_ID_HI:`FR_ID_LO];
    wire [`PRICE_W-1:0]       ord_price = fifo_rd_data[`FR_PRICE_HI:`FR_PRICE_LO];
    wire [`QTY_W-1:0]         ord_qty   = fifo_rd_data[`FR_QTY_HI:`FR_QTY_LO];
    wire [`TS_W-1:0]          ord_ts    = fifo_rd_data[`FR_TS_HI:`FR_TS_LO];
    wire [`CYC_W-1:0]         ord_arr   = fifo_rd_data[`FR_ARR_HI:`FR_ARR_LO];
     
    // 7.  Matching Engine Selection (Sequential vs Pipelined)
    wire                 engine_ord_ready;
    wire                 trade_valid;
    wire                 trade_ready;
    wire [`ID_W-1:0]     trade_buy_id;
    wire [`ID_W-1:0]     trade_sell_id;
    wire [`PRICE_W-1:0]  trade_price;
    wire [`QTY_W-1:0]    trade_qty;
    wire [15:0]          trade_latency;
    wire                 order_accepted;
    wire                 order_done;
    wire                 trade_accepted;
    wire                 engine_err_valid;
    wire [3:0]           engine_err_code;
    wire [`ID_W-1:0]     engine_err_id;
    wire [BIDX_W:0]      buy_count;
    wire [BIDX_W:0]      sell_count;
    wire                 buy_empty;
    wire                 sell_empty;
    wire                 buy_full;
    wire                 sell_full;

    assign fifo_rd_en             = engine_ord_ready;
    assign perf_order_accepted    = order_accepted;
    assign perf_order_done        = order_done;
    assign perf_trade_accepted    = trade_accepted;
    assign engine_trade_latency   = trade_latency;
    assign engine_trade_lat_valid = trade_accepted;

    generate
        if (ENGINE_SEL == 0) begin : g_engine_seq
            engine_seq #(
                .ID_W         (`ID_W),
                .PRICE_W      (`PRICE_W),
                .QTY_W        (`QTY_W),
                .TS_W         (`TS_W),
                .CYC_W        (`CYC_W),
                .BOOK_DEPTH   (BOOK_DEPTH),
                .BIDX_W       (BIDX_W),
                .FIFO_RECORD_W(`FIFO_RECORD_W)
            ) u_engine (
                .clk              (clk),
                .rst              (rst),
                .cycle_cnt        (cycle_cnt),
                .ord_valid        (ord_valid),
                .ord_ready        (engine_ord_ready),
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
                .order_accepted   (order_accepted),
                .order_done       (order_done),
                .trade_accepted   (trade_accepted),
                .err_valid        (engine_err_valid),
                .err_code         (engine_err_code),
                .err_id           (engine_err_id),
                .busy             (engine_busy),
                .buy_count        (buy_count),
                .sell_count       (sell_count),
                .buy_empty        (buy_empty),
                .sell_empty       (sell_empty),
                .buy_full         (buy_full),
                .sell_full        (sell_full)
            );
        end else begin : g_engine_pipe
            engine_pipe #(
                .ID_W            (`ID_W),
                .PRICE_W         (`PRICE_W),
                .QTY_W           (`QTY_W),
                .TS_W            (`TS_W),
                .CYC_W           (`CYC_W),
                .BOOK_DEPTH      (BOOK_DEPTH),
                .BIDX_W          (BIDX_W),
                .FIFO_RECORD_W   (`FIFO_RECORD_W),
                .TRADE_FIFO_DEPTH(TRADE_FIFO_DEPTH),
                .FORWARDING      (FORWARDING)
            ) u_engine (
                .clk              (clk),
                .rst              (rst),
                .cycle_cnt        (cycle_cnt),
                .ord_valid        (ord_valid),
                .ord_ready        (engine_ord_ready),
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
                .order_accepted   (order_accepted),
                .order_done       (order_done),
                .trade_accepted   (trade_accepted),
                .err_valid        (engine_err_valid),
                .err_code         (engine_err_code),
                .err_id           (engine_err_id),
                .busy             (engine_busy),
                .buy_count        (buy_count),
                .sell_count       (sell_count),
                .buy_empty        (buy_empty),
                .sell_empty       (sell_empty),
                .buy_full         (buy_full),
                .sell_full        (sell_full)
            );
        end
    endgenerate
 
    // 8.  Error Merging (Parser > FIFO Overflow > Engine) 
    wire merged_err_valid = parser_err_valid | fifo_overflow | engine_err_valid;
    wire [3:0] merged_err_code = parser_err_valid ? parser_err_code :
                                 fifo_overflow    ? `ERR_FIFO_OVERFLOW :
                                                    engine_err_code;
    wire [`ID_W-1:0] merged_err_id = parser_err_valid ? parser_err_id :
                                     fifo_overflow    ? ord_id :
                                                        engine_err_id;
     
    // 9.  Trade Output Serializer   
    wire tx_valid_w;
    wire [7:0] tx_data_w;
    wire tx_ready_w;

    trade_output u_trade_output (
        .clk                (clk),
        .rst                (rst),
        .trade_valid        (trade_valid),
        .trade_ready        (trade_ready),
        .trade_buy_id       (trade_buy_id),
        .trade_sell_id      (trade_sell_id),
        .trade_price        (trade_price),
        .trade_qty          (trade_qty),
        .trade_latency      (trade_latency),
        .err_valid          (merged_err_valid),
        .err_code           (merged_err_code),
        .err_id             (merged_err_id),
        .dropped_err_pulse  (dropped_err_pulse),
        .stats_req          (perf_snapshot),
        .snap_orders        (snap_orders),
        .snap_trades        (snap_trades),
        .snap_active        (snap_active),
        .snap_min_latency   (snap_min_latency),
        .snap_max_latency   (snap_max_latency),
        .snap_sum_latency   (snap_sum_latency),
        .snap_fifo_hwm      (snap_fifo_hwm),
        .snap_overflow_cnt  (snap_overflow_cnt),
        .snap_dropped_errors(snap_dropped_errors),
        .bench_running      (bench_running),
        .tx_valid           (tx_valid_w),
        .tx_data            (tx_data_w),
        .tx_ready           (tx_ready_w)
    );
 
    // 10. UART TX 
    uart_tx u_uart_tx (
        .clk     (clk),
        .rst     (rst),
        .tx_valid(tx_valid_w),
        .tx_data (tx_data_w),
        .tx_ready(tx_ready_w),
        .tx      (uart_tx_pin)
    );

    // 11. LED Indicators
    reg led_rx_sticky;
    reg led_tx_sticky;
    reg led_err_sticky;

    always @(posedge clk) begin
        if (rst) begin
            led_rx_sticky  <= 1'b0;
            led_tx_sticky  <= 1'b0;
            led_err_sticky <= 1'b0;
        end else begin
            if (rx_byte_valid)            led_rx_sticky  <= 1'b1;
            if (tx_valid_w && tx_ready_w) led_tx_sticky  <= 1'b1;
            if (merged_err_valid)         led_err_sticky <= 1'b1;
        end
    end

    assign led[7] = cycle_cnt[23];                     // Heartbeat ~6 Hz
    assign led[6] = led_rx_sticky;                     // UART RX activity
    assign led[5] = led_tx_sticky;                     // UART TX activity
    assign led[4] = led_err_sticky | bench_running;    // Error flag or Benchmark running
    assign led[3] = !buy_empty;                        // BUY book non-empty
    assign led[2] = !sell_empty;                       // SELL book non-empty
    assign led[1] = engine_busy;                       // Engine busy
    assign led[0] = !fifo_empty;                       // FIFO non-empty

endmodule

