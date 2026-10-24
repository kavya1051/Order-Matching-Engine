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


endmodule