`include "me_defs.vh"

module exec_commit (
    input  wire                  clk,
    input  wire                  rst,

    // Trigger
    input  wire                  start,

    // Incoming order fields
    input  wire                  inc_side,
    input  wire [`ID_W-1:0]      inc_id,
    input  wire [`QTY_W-1:0]     inc_remaining,

    // Best resting order from order_book (already latched in matcher)
    input  wire [`BIDX_W-1:0]    res_idx,
    input  wire [`ID_W-1:0]      res_id,
    input  wire [`PRICE_W-1:0]   res_price,
    input  wire [`QTY_W-1:0]     res_qty,

    // Results (valid 1 cycle after start, held until next start)
    output reg                   done,
    output reg  [`QTY_W-1:0]     trade_qty,
    output reg  [`QTY_W-1:0]     new_inc_remaining,
    output reg  [`QTY_W-1:0]     new_res_qty,
    output reg  [`ID_W-1:0]      trade_buy_id,
    output reg  [`ID_W-1:0]      trade_sell_id,
    output reg  [`PRICE_W-1:0]   trade_price,
    output reg  [`BIDX_W-1:0]    upd_idx,
    output reg  [`QTY_W-1:0]     upd_qty
);

    wire [`QTY_W-1:0] min_qty =
        (inc_remaining <= res_qty) ? inc_remaining : res_qty;
   
    // Registered datapath — 1-cycle latency
    always @(posedge clk) begin
        if (rst) begin
            done              <= 1'b0;
            trade_qty         <= {`QTY_W{1'b0}};
            new_inc_remaining <= {`QTY_W{1'b0}};
            new_res_qty       <= {`QTY_W{1'b0}};
            trade_buy_id      <= {`ID_W{1'b0}};
            trade_sell_id     <= {`ID_W{1'b0}};
            trade_price       <= {`PRICE_W{1'b0}};
            upd_idx           <= {`BIDX_W{1'b0}};
            upd_qty           <= {`QTY_W{1'b0}};
        end else begin
            done <= start;     // done fires exactly 1 cycle after start

            if (start) begin
                trade_qty         <= min_qty;
                new_inc_remaining <= inc_remaining - min_qty;
                new_res_qty       <= res_qty - min_qty;
                trade_price       <= res_price;
                upd_idx           <= res_idx;
                upd_qty           <= res_qty - min_qty;

                if (inc_side == `SIDE_BUY) begin
                    trade_buy_id  <= inc_id;
                    trade_sell_id <= res_id;
                end else begin
                    trade_buy_id  <= res_id;
                    trade_sell_id <= inc_id;
                end
            end
        end
    end

endmodule