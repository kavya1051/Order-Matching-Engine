`include "me_defs.vh"

module matcher_seq (
    input  wire              clk,
    input  wire              rst,

    // Cycle counter for latency stamping
    input  wire [`CYC_W-1:0] cycle_cnt,

    // FIFO read interface
    input  wire              fifo_empty,
    output reg               fifo_rd_en,
    input  wire [`FIFO_RECORD_W-1:0] fifo_rd_data,

    // Order book command port (combinational valid, registered fields)
    output wire              ob_cmd_valid,
    input  wire              ob_cmd_ready,
    output reg  [1:0]        ob_cmd_op,
    output reg               ob_cmd_side,
    output reg  [`BIDX_W-1:0] ob_cmd_idx,
    output reg  [`ID_W-1:0]  ob_cmd_id,
    output reg  [`PRICE_W-1:0] ob_cmd_price,
    output reg  [`QTY_W-1:0] ob_cmd_qty,

    // Order book response port
    input  wire              ob_rsp_valid,
    input  wire              ob_rsp_found,
    input  wire              ob_rsp_full,
    input  wire [`BIDX_W-1:0] ob_rsp_idx,
    input  wire [`ID_W-1:0]  ob_rsp_id,
    input  wire [`PRICE_W-1:0] ob_rsp_price,
    input  wire [`QTY_W-1:0] ob_rsp_qty,

    // exec_commit control (interface compatibility)
    output reg               ec_start,
    input  wire              ec_done,
    input  wire [`QTY_W-1:0] ec_trade_qty,
    input  wire [`QTY_W-1:0] ec_new_inc_rem,
    input  wire [`ID_W-1:0]  ec_trade_buy_id,
    input  wire [`ID_W-1:0]  ec_trade_sell_id,
    input  wire [`PRICE_W-1:0] ec_trade_price,
    input  wire [`BIDX_W-1:0] ec_upd_idx,
    input  wire [`QTY_W-1:0] ec_upd_qty,

    // Trade output (wired directly to internal trade registers)
    output wire              trade_valid,
    input  wire              trade_ready,
    output wire [`ID_W-1:0]  trade_buy_id,
    output wire [`ID_W-1:0]  trade_sell_id,
    output wire [`PRICE_W-1:0] trade_price,
    output wire [`QTY_W-1:0] trade_qty,
    output reg  [15:0]       trade_latency,

    // Control / status
    output reg               order_accepted,
    output reg               order_done,
    output reg               trade_accepted,
    output reg               err_valid,
    output reg  [3:0]        err_code,
    output reg  [`ID_W-1:0]  err_id,
    output reg               busy
);

    // FSM state encoding (4-bit localparam)
    localparam S_IDLE         = 4'd0;
    localparam S_P0_POP       = 4'd1;
    localparam S_P1_FIND      = 4'd2;
    localparam S_P1_WAIT      = 4'd3;
    localparam S_P2_PIPE1     = 4'd4;
    localparam S_P2_PIPE2     = 4'd5;
    localparam S_P2_UPD       = 4'd6;
    localparam S_P2_UPD_WAIT  = 4'd7;
    localparam S_P2_TRADE     = 4'd8;
    localparam S_P2_LOOP      = 4'd9;
    localparam S_INSERT       = 4'd10;
    localparam S_INSERT_WAIT  = 4'd11;
    localparam S_DONE         = 4'd12;

    reg [3:0] state;

    
    // Latched incoming order fields
    
    reg               inc_side_r;
    reg [`ID_W-1:0]   inc_id_r;
    reg [`PRICE_W-1:0] inc_price_r;
    reg [`QTY_W-1:0]  inc_remaining_r;
    reg [`CYC_W-1:0]  inc_arrival_r;

    // Opposite book side
    wire opp_side = ~inc_side_r;

    
    // Pipeline Stage 1 intermediate registers (Captures ob_rsp_* directly)
    
    reg [`ID_W-1:0]    p1_res_id;
    reg [`PRICE_W-1:0] p1_res_price;
    reg [`QTY_W-1:0]   p1_res_qty;
    reg [`BIDX_W-1:0]  p1_res_idx;
    reg [`QTY_W-1:0]   p1_inc_qty;
    reg [`ID_W-1:0]    p1_inc_id;
    reg                p1_inc_side;
    reg                p1_inc_smaller;

    
    // Pipeline Stage 2 intermediate registers (Math and ID routing)
    
    reg [`QTY_W-1:0]   p2_trade_qty;
    reg [`PRICE_W-1:0] p2_trade_price;
    reg [`ID_W-1:0]    p2_buy_id;
    reg [`ID_W-1:0]    p2_sell_id;
    reg [`BIDX_W-1:0]  p2_res_idx;
    reg [`QTY_W-1:0]   p2_res_qty;
    reg [`QTY_W-1:0]   p2_inc_qty;

    
    // Internal registers wired directly to output ports (resolves Synth 8-6014)
    
    reg [`QTY_W-1:0]   r_trade_qty;
    reg [`PRICE_W-1:0] r_trade_price;
    reg [`ID_W-1:0]    r_buy_id;
    reg [`ID_W-1:0]    r_sell_id;
    reg [`BIDX_W-1:0]  r_upd_idx;
    reg [`QTY_W-1:0]   r_upd_qty;
    reg [`QTY_W-1:0]   r_new_rem;

    // Direct wiring to module output ports
    assign trade_buy_id  = r_buy_id;
    assign trade_sell_id = r_sell_id;
    assign trade_price   = r_trade_price;
    assign trade_qty     = r_trade_qty;
    assign trade_valid   = (state == S_P2_TRADE);

    
    // ob_cmd: combinational command bus asserted during command states
    
    assign ob_cmd_valid = (state == S_P1_FIND) ||
                          (state == S_P2_UPD)  ||
                          (state == S_INSERT);

    always @(*) begin
        ob_cmd_op    = 2'd0;
        ob_cmd_side  = 1'b0;
        ob_cmd_idx   = {`BIDX_W{1'b0}};
        ob_cmd_id    = {`ID_W{1'b0}};
        ob_cmd_price = {`PRICE_W{1'b0}};
        ob_cmd_qty   = {`QTY_W{1'b0}};

        case (state)
            S_P1_FIND: begin
                ob_cmd_op   = `OP_FIND_BEST;
                ob_cmd_side = opp_side;
            end
            S_P2_UPD: begin
                ob_cmd_op   = `OP_UPDATE;
                ob_cmd_side = opp_side;
                ob_cmd_idx  = r_upd_idx;
                ob_cmd_qty  = r_upd_qty;
            end
            S_INSERT: begin
                ob_cmd_op    = `OP_INSERT;
                ob_cmd_side  = inc_side_r;
                ob_cmd_id    = inc_id_r;
                ob_cmd_price = inc_price_r;
                ob_cmd_qty   = inc_remaining_r;
            end
            default: ;
        endcase
    end

    
    // Robust hardware latency calculation with underflow protection
    
    wire [`CYC_W-1:0] raw_latency = (cycle_cnt >= inc_arrival_r) ?
                                    (cycle_cnt - inc_arrival_r) :
                                    cycle_cnt;
    wire [15:0] sat_latency =
        (raw_latency[`CYC_W-1:16] != {(`CYC_W-16){1'b0}}) ?
        16'hFFFF : raw_latency[15:0];

    // Price crossing eligibility helper
    wire price_crosses = (inc_side_r == `SIDE_BUY)  ? (ob_rsp_price <= inc_price_r) :
                         (inc_side_r == `SIDE_SELL) ? (ob_rsp_price >= inc_price_r) : 1'b0;

    
    // Main Sequential FSM
    
    always @(posedge clk) begin
        if (rst) begin
            state           <= S_IDLE;
            fifo_rd_en      <= 1'b0;
            ec_start        <= 1'b0;
            trade_latency   <= 16'd0;
            order_accepted  <= 1'b0;
            order_done      <= 1'b0;
            trade_accepted  <= 1'b0;
            err_valid       <= 1'b0;
            err_code        <= 4'd0;
            err_id          <= {`ID_W{1'b0}};
            busy            <= 1'b0;

            inc_side_r      <= 1'b0;
            inc_id_r        <= {`ID_W{1'b0}};
            inc_price_r     <= {`PRICE_W{1'b0}};
            inc_remaining_r <= {`QTY_W{1'b0}};
            inc_arrival_r   <= {`CYC_W{1'b0}};

            p1_res_id       <= {`ID_W{1'b0}};
            p1_res_price    <= {`PRICE_W{1'b0}};
            p1_res_qty      <= {`QTY_W{1'b0}};
            p1_res_idx      <= {`BIDX_W{1'b0}};
            p1_inc_qty      <= {`QTY_W{1'b0}};
            p1_inc_id       <= {`ID_W{1'b0}};
            p1_inc_side     <= 1'b0;
            p1_inc_smaller  <= 1'b0;

            p2_trade_qty    <= {`QTY_W{1'b0}};
            p2_trade_price  <= {`PRICE_W{1'b0}};
            p2_buy_id       <= {`ID_W{1'b0}};
            p2_sell_id      <= {`ID_W{1'b0}};
            p2_res_idx      <= {`BIDX_W{1'b0}};
            p2_res_qty      <= {`QTY_W{1'b0}};
            p2_inc_qty      <= {`QTY_W{1'b0}};

            r_trade_qty     <= {`QTY_W{1'b0}};
            r_trade_price   <= {`PRICE_W{1'b0}};
            r_buy_id        <= {`ID_W{1'b0}};
            r_sell_id       <= {`ID_W{1'b0}};
            r_upd_idx       <= {`BIDX_W{1'b0}};
            r_upd_qty       <= {`QTY_W{1'b0}};
            r_new_rem       <= {`QTY_W{1'b0}};
        end else begin
            // Default: clear single-cycle output pulses
            order_accepted <= 1'b0;
            order_done     <= 1'b0;
            trade_accepted <= 1'b0;
            err_valid      <= 1'b0;
            err_code       <= 4'd0;
            err_id         <= {`ID_W{1'b0}};
            fifo_rd_en     <= 1'b0;
            ec_start       <= 1'b0;

            case (state)
                
                // S_IDLE: wait for pending order in FIFO
                
                S_IDLE: begin
                    busy <= 1'b0;
                    if (!fifo_empty) begin
                        state <= S_P0_POP;
                    end
                end

                
                // S_P0_POP: consume order record from FWFT FIFO
                
                S_P0_POP: begin
                    fifo_rd_en      <= 1'b1;
                    inc_side_r      <= fifo_rd_data[`FR_SIDE_BIT];
                    inc_id_r        <= fifo_rd_data[`FR_ID_HI   : `FR_ID_LO   ];
                    inc_price_r     <= fifo_rd_data[`FR_PRICE_HI: `FR_PRICE_LO];
                    inc_remaining_r <= fifo_rd_data[`FR_QTY_HI  : `FR_QTY_LO  ];
                    inc_arrival_r   <= fifo_rd_data[`FR_ARR_HI  : `FR_ARR_LO  ];
                    order_accepted  <= 1'b1;
                    busy            <= 1'b1;
                    state           <= S_P1_FIND;
                end

                
                // S_P1_FIND: issue OP_FIND_BEST to opposite side of order book
                
                S_P1_FIND: begin
                    if (ob_cmd_ready) begin
                        state <= S_P1_WAIT;
                    end
                end

                
                // S_P1_WAIT: wait for order_book response; evaluate match
                
                S_P1_WAIT: begin
                    if (ob_rsp_valid) begin
                        // Actively test ob_rsp_found, ob_rsp_qty, and crossing price
                        if (ob_rsp_found && (ob_rsp_qty > {`QTY_W{1'b0}}) && price_crosses) begin
                            // Pipeline Stage 1: Latch resting order inputs & compare quantities
                            p1_res_id      <= ob_rsp_id;
                            p1_res_price   <= ob_rsp_price;
                            p1_res_qty     <= ob_rsp_qty;
                            p1_res_idx     <= ob_rsp_idx;
                            p1_inc_qty     <= inc_remaining_r;
                            p1_inc_id      <= inc_id_r;
                            p1_inc_side    <= inc_side_r;
                            p1_inc_smaller <= (inc_remaining_r < ob_rsp_qty);
                            ec_start       <= 1'b1;
                            state          <= S_P2_PIPE1;
                        end else begin
                            // No eligible matching order in opposite book
                            if (inc_remaining_r > {`QTY_W{1'b0}}) begin
                                state <= S_INSERT;
                            end else begin
                                state <= S_DONE;
                            end
                        end
                    end
                end

                
                // S_P2_PIPE1: Execution Pipeline Stage 1 -> Stage 2
                // Compute trade quantity and route IDs based on incoming order side
                
                S_P2_PIPE1: begin
                    ec_start       <= 1'b0;
                    p2_trade_qty   <= p1_inc_smaller ? p1_inc_qty : p1_res_qty;
                    p2_trade_price <= p1_res_price;
                    p2_res_idx     <= p1_res_idx;
                    p2_res_qty     <= p1_res_qty;
                    p2_inc_qty     <= p1_inc_qty;

                    if (p1_inc_side == `SIDE_BUY) begin
                        p2_buy_id  <= p1_inc_id;
                        p2_sell_id <= p1_res_id;
                    end else begin
                        p2_buy_id  <= p1_res_id;
                        p2_sell_id <= p1_inc_id;
                    end
                    state <= S_P2_PIPE2;
                end

                
                // S_P2_PIPE2: Execution Pipeline Stage 2 -> Stage 3
                // Compute remainder subtractions and register outputs
                
                S_P2_PIPE2: begin
                    r_trade_qty   <= p2_trade_qty;
                    r_trade_price <= p2_trade_price;
                    r_buy_id      <= p2_buy_id;
                    r_sell_id     <= p2_sell_id;
                    r_upd_idx     <= p2_res_idx;
                    r_upd_qty     <= p2_res_qty - p2_trade_qty;
                    r_new_rem     <= p2_inc_qty - p2_trade_qty;
                    trade_latency <= sat_latency;
                    state         <= S_P2_UPD;
                end

                
                // S_P2_UPD: issue OP_UPDATE to reduce/delete resting slot
                
                S_P2_UPD: begin
                    if (ob_cmd_ready) begin
                        state <= S_P2_UPD_WAIT;
                    end
                end

                
                // S_P2_UPD_WAIT: wait for book update completion
                
                S_P2_UPD_WAIT: begin
                    if (ob_rsp_valid) begin
                        state <= S_P2_TRADE;
                    end
                end

                
                // S_P2_TRADE: present trade to trade_output; stall on !trade_ready
                
                S_P2_TRADE: begin
                    if (trade_ready) begin
                        trade_accepted <= 1'b1;
                        state          <= S_P2_LOOP;
                    end
                end

                
                // S_P2_LOOP: evaluate remainder; loop back or complete
                
                S_P2_LOOP: begin
                    inc_remaining_r <= r_new_rem;
                    if (r_new_rem > {`QTY_W{1'b0}}) begin
                        state <= S_P1_FIND;
                    end else begin
                        state <= S_DONE;
                    end
                end

                
                // S_INSERT: insert remaining unfilled quantity on own side
                
                S_INSERT: begin
                    if (ob_cmd_ready) begin
                        state <= S_INSERT_WAIT;
                    end
                end

                
                // S_INSERT_WAIT: wait for order insertion; report full error if dropped
                
                S_INSERT_WAIT: begin
                    if (ob_rsp_valid) begin
                        if (ob_rsp_full) begin
                            err_valid <= 1'b1;
                            err_code  <= `ERR_BOOK_FULL;
                            err_id    <= inc_id_r;
                        end
                        state <= S_DONE;
                    end
                end

                
                // S_DONE: pulse order_done; return to IDLE
                
                S_DONE: begin
                    order_done <= 1'b1;
                    state      <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                    busy  <= 1'b0;
                end
            endcase
        end
    end

endmodule
