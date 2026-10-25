`timescale 1ns / 1ps
`include "me_defs.vh"

module match_pipe #(
    parameter ID_W          = 16,
    parameter PRICE_W       = 16,
    parameter QTY_W         = 16,
    parameter TS_W          = 16,
    parameter CYC_W         = 32,
    parameter FIFO_RECORD_W = 97,
    parameter FORWARDING    = 1
) (
    input  wire                      clk,
    input  wire                      rst,
    input  wire [CYC_W-1:0]          cycle_cnt,

    // Input FIFO interface
    input  wire                      fifo_empty,
    output reg                       fifo_rd_en,
    input  wire [FIFO_RECORD_W-1:0]  fifo_rd_data,

    // BUY Book interface
    input  wire                      buy_head_valid,
    input  wire [ID_W-1:0]           buy_head_id,
    input  wire [PRICE_W-1:0]        buy_head_price,
    input  wire [QTY_W-1:0]          buy_head_qty,
    input  wire                      buy_next_valid,
    input  wire [ID_W-1:0]           buy_next_id,
    input  wire [PRICE_W-1:0]        buy_next_price,
    input  wire [QTY_W-1:0]          buy_next_qty,
    input  wire                      buy_empty,
    input  wire                      buy_full,
    input  wire                      buy_ins_rejected,
    output reg                       buy_ins_valid,
    output reg  [ID_W-1:0]           buy_ins_id,
    output reg  [PRICE_W-1:0]        buy_ins_price,
    output reg  [QTY_W-1:0]          buy_ins_qty,
    output reg                       buy_pop_valid,
    output reg                       buy_upd_valid,
    output reg  [QTY_W-1:0]          buy_upd_qty,

    // SELL Book interface
    input  wire                      sell_head_valid,
    input  wire [ID_W-1:0]           sell_head_id,
    input  wire [PRICE_W-1:0]        sell_head_price,
    input  wire [QTY_W-1:0]          sell_head_qty,
    input  wire                      sell_next_valid,
    input  wire [ID_W-1:0]           sell_next_id,
    input  wire [PRICE_W-1:0]        sell_next_price,
    input  wire [QTY_W-1:0]          sell_next_qty,
    input  wire                      sell_empty,
    input  wire                      sell_full,
    input  wire                      sell_ins_rejected,
    output reg                       sell_ins_valid,
    output reg  [ID_W-1:0]           sell_ins_id,
    output reg  [PRICE_W-1:0]        sell_ins_price,
    output reg  [QTY_W-1:0]          sell_ins_qty,
    output reg                       sell_pop_valid,
    output reg                       sell_upd_valid,
    output reg  [QTY_W-1:0]          sell_upd_qty,

    // Trade output interface
    input  wire                      trade_ready,
    output reg                       trade_valid,
    output reg  [ID_W-1:0]           trade_buy_id,
    output reg  [ID_W-1:0]           trade_sell_id,
    output reg  [PRICE_W-1:0]        trade_price,
    output reg  [QTY_W-1:0]          trade_qty,
    output reg  [15:0]               trade_latency,

    // Status and event pulses
    output reg                       order_accepted,
    output reg                       order_done,
    output reg                       trade_accepted,
    output reg                       err_valid,
    output reg  [3:0]                err_code,
    output reg  [ID_W-1:0]           err_id,
    output wire                      busy
);


    // Control & Stall signals
    
    wire stall_p3;
    wire stall_p2;
    reg  stall_p1;
    reg  stall_p0;

    // P3 stalls only if trade output is not ready when a trade is valid
    assign stall_p3 = trade_valid && !trade_ready;
    assign stall_p2 = stall_p3;

    // Multi-match loop flag
    reg looping_r;

    
    // Stage Registers Declarations
    
    // P0: Fetch / Decode Stage
    reg               p0_valid;
    reg               p0_side;
    reg [ID_W-1:0]    p0_id;
    reg [PRICE_W-1:0] p0_price;
    reg [QTY_W-1:0]   p0_qty;
    reg [TS_W-1:0]    p0_ts;
    reg [CYC_W-1:0]   p0_arrival;

    // P1: Compare Stage
    reg               p1_valid;
    reg               p1_side;
    reg [ID_W-1:0]    p1_id;
    reg [PRICE_W-1:0] p1_price;
    reg [QTY_W-1:0]   p1_rem_qty;
    reg [TS_W-1:0]    p1_ts;
    reg [CYC_W-1:0]   p1_arrival;

    // P2: Execute Stage
    reg               p2_valid;
    reg               p2_is_match;
    reg               p2_side;
    reg [ID_W-1:0]    p2_id;
    reg [PRICE_W-1:0] p2_price;
    reg [QTY_W-1:0]   p2_rem_qty;
    reg [CYC_W-1:0]   p2_arrival;
    reg [ID_W-1:0]    p2_res_id;
    reg [PRICE_W-1:0] p2_res_price;
    reg [QTY_W-1:0]   p2_res_qty;

    // P3: Commit Stage
    reg               p3_valid;
    reg               p3_is_match;
    reg               p3_side;
    reg [ID_W-1:0]    p3_id;
    reg [PRICE_W-1:0] p3_price;
    reg [QTY_W-1:0]   p3_trade_qty;
    reg [QTY_W-1:0]   p3_new_rem;
    reg [QTY_W-1:0]   p3_new_res;
    reg [ID_W-1:0]    p3_buy_id;
    reg [ID_W-1:0]    p3_sell_id;
    reg [PRICE_W-1:0] p3_trade_price;
    reg [CYC_W-1:0]   p3_arrival;

    // FIFO read control
    always @(*) begin
        fifo_rd_en = !fifo_empty && !p0_valid && !looping_r;
    end

    // Opposite book head selection (with forwarding if enabled)
    wire              opp_valid;
    wire [ID_W-1:0]   opp_id;
    wire [PRICE_W-1:0] opp_price;
    wire [QTY_W-1:0]  opp_qty;

    generate
        if (FORWARDING == 1) begin : g_fwd
            assign opp_valid = (p1_side == `SIDE_BUY) ? sell_next_valid : buy_next_valid;
            assign opp_id    = (p1_side == `SIDE_BUY) ? sell_next_id    : buy_next_id;
            assign opp_price = (p1_side == `SIDE_BUY) ? sell_next_price : buy_next_price;
            assign opp_qty   = (p1_side == `SIDE_BUY) ? sell_next_qty   : buy_next_qty;
        end else begin : g_no_fwd
            assign opp_valid = (p1_side == `SIDE_BUY) ? sell_head_valid : buy_head_valid;
            assign opp_id    = (p1_side == `SIDE_BUY) ? sell_head_id    : buy_head_id;
            assign opp_price = (p1_side == `SIDE_BUY) ? sell_head_price : buy_head_price;
            assign opp_qty   = (p1_side == `SIDE_BUY) ? sell_head_qty   : buy_head_qty;
        end
    endgenerate
    
    // Crossing condition:
    //   BUY  : opp_price <= inc_price
    //   SELL : opp_price >= inc_price
    wire p1_cross = opp_valid && ((p1_side == `SIDE_BUY) ? (opp_price <= p1_price)
                                                         : (opp_price >= p1_price));

    // Hazard check when FORWARDING == 0
    always @(*) begin
        stall_p1 = stall_p2;
        if (FORWARDING == 0) begin
            // If P2 or P3 is updating the opposite book, stall P1
            if (p2_valid || p3_valid) begin
                stall_p1 = 1'b1;
            end
        end
        stall_p0 = stall_p1 || looping_r;
    end

    // Execution calculations
    wire [QTY_W-1:0]  calc_trade_qty = (p2_rem_qty < p2_res_qty) ? p2_rem_qty : p2_res_qty;
    wire [QTY_W-1:0]  calc_new_rem   = p2_rem_qty - calc_trade_qty;
    wire [QTY_W-1:0]  calc_new_res   = p2_res_qty - calc_trade_qty;

    assign busy = p0_valid || p1_valid || p2_valid || p3_valid || looping_r;


    // Pipeline Sequential Control
    
    always @(posedge clk) begin
        if (rst) begin
            p0_valid        <= 1'b0;
            p0_side         <= 1'b0;
            p0_id           <= {ID_W{1'b0}};
            p0_price        <= {PRICE_W{1'b0}};
            p0_qty          <= {QTY_W{1'b0}};
            p0_ts           <= {TS_W{1'b0}};
            p0_arrival      <= {CYC_W{1'b0}};

            p1_valid        <= 1'b0;
            p1_side         <= 1'b0;
            p1_id           <= {ID_W{1'b0}};
            p1_price        <= {PRICE_W{1'b0}};
            p1_rem_qty      <= {QTY_W{1'b0}};
            p1_ts           <= {TS_W{1'b0}};
            p1_arrival      <= {CYC_W{1'b0}};

            p2_valid        <= 1'b0;
            p2_is_match     <= 1'b0;
            p2_side         <= 1'b0;
            p2_id           <= {ID_W{1'b0}};
            p2_price        <= {PRICE_W{1'b0}};
            p2_rem_qty      <= {QTY_W{1'b0}};
            p2_arrival      <= {CYC_W{1'b0}};
            p2_res_id       <= {ID_W{1'b0}};
            p2_res_price    <= {PRICE_W{1'b0}};
            p2_res_qty      <= {QTY_W{1'b0}};

            p3_valid        <= 1'b0;
            p3_is_match     <= 1'b0;
            p3_side         <= 1'b0;
            p3_id           <= {ID_W{1'b0}};
            p3_price        <= {PRICE_W{1'b0}};
            p3_trade_qty    <= {QTY_W{1'b0}};
            p3_new_rem      <= {QTY_W{1'b0}};
            p3_new_res      <= {QTY_W{1'b0}};
            p3_buy_id       <= {ID_W{1'b0}};
            p3_sell_id      <= {ID_W{1'b0}};
            p3_trade_price  <= {PRICE_W{1'b0}};
            p3_arrival      <= {CYC_W{1'b0}};

            looping_r       <= 1'b0;
            order_accepted  <= 1'b0;
            order_done      <= 1'b0;
            trade_accepted  <= 1'b0;
            err_valid       <= 1'b0;
            err_code        <= 4'd0;
            err_id          <= {ID_W{1'b0}};

            trade_valid     <= 1'b0;
            trade_buy_id    <= {ID_W{1'b0}};
            trade_sell_id   <= {ID_W{1'b0}};
            trade_price     <= {PRICE_W{1'b0}};
            trade_qty       <= {QTY_W{1'b0}};
            trade_latency   <= 16'd0;

            buy_ins_valid   <= 1'b0;
            buy_ins_id      <= {ID_W{1'b0}};
            buy_ins_price   <= {PRICE_W{1'b0}};
            buy_ins_qty     <= {QTY_W{1'b0}};
            buy_pop_valid   <= 1'b0;
            buy_upd_valid   <= 1'b0;
            buy_upd_qty     <= {QTY_W{1'b0}};

            sell_ins_valid  <= 1'b0;
            sell_ins_id     <= {ID_W{1'b0}};
            sell_ins_price  <= {PRICE_W{1'b0}};
            sell_ins_qty    <= {QTY_W{1'b0}};
            sell_pop_valid  <= 1'b0;
            sell_upd_valid  <= 1'b0;
            sell_upd_qty    <= {QTY_W{1'b0}};
        end
        else begin
            // Default 1-cycle pulses
            order_accepted <= 1'b0;
            order_done     <= 1'b0;
            trade_accepted <= 1'b0;
            err_valid      <= 1'b0;

            buy_ins_valid  <= 1'b0;
            buy_pop_valid  <= 1'b0;
            buy_upd_valid  <= 1'b0;
            sell_ins_valid <= 1'b0;
            sell_pop_valid <= 1'b0;
            sell_upd_valid <= 1'b0;

            // Clear trade_valid if accepted by downstream
            if (trade_valid && trade_ready) begin
                trade_valid    <= 1'b0;
                trade_accepted <= 1'b1;
            end

            // Check for book insertion rejection from previous cycle insert
            if (buy_ins_rejected) begin
                err_valid <= 1'b1;
                err_code  <= `ERR_BOOK_FULL;
                err_id    <= buy_ins_id;
            end
            if (sell_ins_rejected) begin
                err_valid <= 1'b1;
                err_code  <= `ERR_BOOK_FULL;
                err_id    <= sell_ins_id;
            end

            // P3 -> Commit Stage Execution
            
            if (p3_valid && !stall_p3) begin
                p3_valid <= 1'b0;

                if (p3_is_match) begin
                    // Emit trade output
                    trade_valid   <= 1'b1;
                    trade_buy_id  <= p3_buy_id;
                    trade_sell_id <= p3_sell_id;
                    trade_price   <= p3_trade_price;
                    trade_qty     <= p3_trade_qty;

                    // Saturating 16-bit latency
                    if ((cycle_cnt - p3_arrival) > 32'hFFFF)
                        trade_latency <= 16'hFFFF;
                    else
                        trade_latency <= (cycle_cnt - p3_arrival);

                    // Update resting book
                    if (p3_side == `SIDE_BUY) begin
                        // Resting order was SELL
                        if (p3_new_res == 0) begin
                            sell_pop_valid <= 1'b1;
                        end else begin
                            sell_upd_valid <= 1'b1;
                            sell_upd_qty   <= p3_new_res;
                        end
                    end else begin
                        // Resting order was BUY
                        if (p3_new_res == 0) begin
                            buy_pop_valid <= 1'b1;
                        end else begin
                            buy_upd_valid <= 1'b1;
                            buy_upd_qty   <= p3_new_res;
                        end
                    end

                    // Check incoming order remainder
                    if (p3_new_rem == 0) begin
                        looping_r  <= 1'b0;
                        order_done <= 1'b1;
                    end else begin
                        // Multi-match loop: reload remainder into P1
                        looping_r       <= 1'b1;
                        p1_valid        <= 1'b1;
                        p1_side         <= p3_side;
                        p1_id           <= p3_id;
                        p1_price        <= p3_price;
                        p1_rem_qty      <= p3_new_rem;
                        p1_arrival      <= p3_arrival;
                    end
                end else begin
                    // Non-crossing order: insert remainder into own book
                    if (p3_side == `SIDE_BUY) begin
                        buy_ins_valid <= 1'b1;
                        buy_ins_id    <= p3_id;
                        buy_ins_price <= p3_price;
                        buy_ins_qty   <= p3_new_rem;
                    end else begin
                        sell_ins_valid <= 1'b1;
                        sell_ins_id    <= p3_id;
                        sell_ins_price <= p3_price;
                        sell_ins_qty   <= p3_new_rem;
                    end
                    looping_r  <= 1'b0;
                    order_done <= 1'b1;
                end
            end

            
            // P2 -> P3 Advance
            if (!stall_p2) begin
                if (p2_valid) begin
                    p3_valid       <= 1'b1;
                    p3_is_match    <= p2_is_match;
                    p3_side        <= p2_side;
                    p3_id          <= p2_id;
                    p3_price       <= p2_price;
                    p3_arrival     <= p2_arrival;
                    p2_valid       <= 1'b0;

                    if (p2_is_match) begin
                        p3_trade_qty   <= calc_trade_qty;
                        p3_new_rem     <= calc_new_rem;
                        p3_new_res     <= calc_new_res;
                        p3_trade_price <= p2_res_price;
                        p3_buy_id      <= (p2_side == `SIDE_BUY) ? p2_id     : p2_res_id;
                        p3_sell_id     <= (p2_side == `SIDE_BUY) ? p2_res_id : p2_id;
                    end else begin
                        p3_trade_qty   <= {QTY_W{1'b0}};
                        p3_new_rem     <= p2_rem_qty;
                        p3_new_res     <= {QTY_W{1'b0}};
                    end
                end
            end

            
            // P1 -> P2 Advance
            
            if (!stall_p1) begin
                if (p1_valid) begin
                    p2_valid     <= 1'b1;
                    p2_side      <= p1_side;
                    p2_id        <= p1_id;
                    p2_price     <= p1_price;
                    p2_rem_qty   <= p1_rem_qty;
                    p2_arrival   <= p1_arrival;
                    p1_valid     <= 1'b0;

                    if (p1_cross) begin
                        p2_is_match  <= 1'b1;
                        p2_res_id    <= opp_id;
                        p2_res_price <= opp_price;
                        p2_res_qty   <= opp_qty;
                    end else begin
                        p2_is_match  <= 1'b0;
                    end
                end
            end
            
            
            // P0 -> P1 Advance
            
            if (!stall_p0) begin
                if (p0_valid) begin
                    p1_valid   <= 1'b1;
                    p1_side    <= p0_side;
                    p1_id      <= p0_id;
                    p1_price   <= p0_price;
                    p1_rem_qty <= p0_qty;
                    p1_ts      <= p0_ts;
                    p1_arrival <= p0_arrival;
                    p0_valid   <= 1'b0;
                end
            end

            
            // FIFO -> P0 Read
            
            if (fifo_rd_en) begin
                p0_valid       <= 1'b1;
                order_accepted <= 1'b1;
                // Unpack FIFO record
                p0_side    <= fifo_rd_data[`FR_SIDE_BIT];
                p0_id      <= fifo_rd_data[`FR_ID_HI:`FR_ID_LO];
                p0_price   <= fifo_rd_data[`FR_PRICE_HI:`FR_PRICE_LO];
                p0_qty     <= fifo_rd_data[`FR_QTY_HI:`FR_QTY_LO];
                p0_ts      <= fifo_rd_data[`FR_TS_HI:`FR_TS_LO];
                p0_arrival <= fifo_rd_data[`FR_ARR_HI:`FR_ARR_LO];
            end 
                       
        end
    end
endmodule