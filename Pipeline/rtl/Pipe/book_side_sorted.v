`timescale 1ns / 1ps

module book_side_sorted #(
    parameter DEPTH   = 16,
    parameter SIDE    = 0,     // 0 = BUY, 1 = SELL
    parameter ID_W    = 16,
    parameter PRICE_W = 16,
    parameter QTY_W   = 16,
    parameter COUNT_W = 5      // ceil(log2(DEPTH+1))
) (
    input  wire                 clk,
    input  wire                 rst,

    // Insert command
    input  wire                 ins_valid,
    input  wire [ID_W-1:0]      ins_id,
    input  wire [PRICE_W-1:0]   ins_price,
    input  wire [QTY_W-1:0]     ins_qty,

    // Pop head command
    input  wire                 pop_valid,

    // Update head command
    input  wire                 upd_valid,
    input  wire [QTY_W-1:0]     upd_qty,

    // Current Head Outputs (Slot 0)
    output wire                 head_valid,
    output wire [ID_W-1:0]      head_id,
    output wire [PRICE_W-1:0]   head_price,
    output wire [QTY_W-1:0]     head_qty,

    // Combinational Next Head Outputs (for forwarding unit)
    output reg                  next_head_valid,
    output reg  [ID_W-1:0]      next_head_id,
    output reg  [PRICE_W-1:0]   next_head_price,
    output reg  [QTY_W-1:0]     next_head_qty,

    // Status
    output wire [COUNT_W-1:0]   count,
    output wire                 empty,
    output wire                 full,
    output reg                  ins_rejected
);

    // Storage registers
    reg [ID_W-1:0]    slot_id    [0:DEPTH-1];
    reg [PRICE_W-1:0] slot_price [0:DEPTH-1];
    reg [QTY_W-1:0]   slot_qty   [0:DEPTH-1];
    reg [COUNT_W-1:0] count_r;

    assign count = count_r;
    assign empty = (count_r == 0);
    assign full  = (count_r == DEPTH[COUNT_W-1:0]);

    assign head_valid = (count_r > 0);
    assign head_id    = slot_id[0];
    assign head_price = slot_price[0];
    assign head_qty   = slot_qty[0];

    // Compute insertion position combinationally across all slots
    // Equal-or-better condition:
    //   BUY  (SIDE=0): price >= ins_price
    //   SELL (SIDE=1): price <= ins_price
    reg [COUNT_W-1:0] ins_idx;
    integer c_idx;
    always @(*) begin
        ins_idx = {COUNT_W{1'b0}};
        for (c_idx = 0; c_idx < DEPTH; c_idx = c_idx + 1) begin
            if (c_idx < count_r) begin
                if (SIDE == 0) begin
                    if (slot_price[c_idx] >= ins_price)
                        ins_idx = ins_idx + 1'b1;
                end else begin
                    if (slot_price[c_idx] <= ins_price)
                        ins_idx = ins_idx + 1'b1;
                end
            end
        end
    end

    // Fast check if new inserted order becomes the new head (beats slot 0)
    // Strictly better: BUY -> ins_price > slot_price[0], SELL -> ins_price < slot_price[0]
    wire is_new_head = (count_r == 0) || ((SIDE == 0) ? (ins_price > slot_price[0])
                                                      : (ins_price < slot_price[0]));

    // Combinational Next Head View
    always @(*) begin
        if (rst) begin
            next_head_valid = 1'b0;
            next_head_id    = {ID_W{1'b0}};
            next_head_price = {PRICE_W{1'b0}};
            next_head_qty   = {QTY_W{1'b0}};
        end else if (upd_valid && (count_r > 0)) begin
            next_head_valid = 1'b1;
            next_head_id    = slot_id[0];
            next_head_price = slot_price[0];
            next_head_qty   = upd_qty;
        end else if (pop_valid) begin
            next_head_valid = (count_r > 1);
            next_head_id    = (count_r > 1) ? slot_id[1]    : {ID_W{1'b0}};
            next_head_price = (count_r > 1) ? slot_price[1] : {PRICE_W{1'b0}};
            next_head_qty   = (count_r > 1) ? slot_qty[1]   : {QTY_W{1'b0}};
        end else if (ins_valid && (count_r < DEPTH[COUNT_W-1:0])) begin
            next_head_valid = 1'b1;
            if (is_new_head) begin
                next_head_id    = ins_id;
                next_head_price = ins_price;
                next_head_qty   = ins_qty;
            end else begin
                next_head_id    = slot_id[0];
                next_head_price = slot_price[0];
                next_head_qty   = slot_qty[0];
            end
        end else begin
            next_head_valid = (count_r > 0);
            next_head_id    = slot_id[0];
            next_head_price = slot_price[0];
            next_head_qty   = slot_qty[0];
        end
    end

    // Sequential update / shift registers
    integer i;
    always @(posedge clk) begin
        if (rst) begin
            count_r      <= {COUNT_W{1'b0}};
            ins_rejected <= 1'b0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                slot_id[i]    <= {ID_W{1'b0}};
                slot_price[i] <= {PRICE_W{1'b0}};
                slot_qty[i]   <= {QTY_W{1'b0}};
            end
        end else begin
            ins_rejected <= 1'b0;

            if (upd_valid) begin
                if (count_r > 0) begin
                    slot_qty[0] <= upd_qty;
                end
            end else if (pop_valid) begin
                if (count_r > 0) begin
                    count_r <= count_r - 1'b1;
                    for (i = 0; i < DEPTH - 1; i = i + 1) begin
                        slot_id[i]    <= slot_id[i+1];
                        slot_price[i] <= slot_price[i+1];
                        slot_qty[i]   <= slot_qty[i+1];
                    end
                    slot_id[DEPTH-1]    <= {ID_W{1'b0}};
                    slot_price[DEPTH-1] <= {PRICE_W{1'b0}};
                    slot_qty[DEPTH-1]   <= {QTY_W{1'b0}};
                end
            end else if (ins_valid) begin
                if (count_r == DEPTH[COUNT_W-1:0]) begin
                    ins_rejected <= 1'b1;
                end else begin
                    count_r <= count_r + 1'b1;
                    for (i = 0; i < DEPTH; i = i + 1) begin
                        if (i == ins_idx) begin
                            slot_id[i]    <= ins_id;
                            slot_price[i] <= ins_price;
                            slot_qty[i]   <= ins_qty;
                        end else if (i > ins_idx) begin
                            slot_id[i]    <= slot_id[i-1];
                            slot_price[i] <= slot_price[i-1];
                            slot_qty[i]   <= slot_qty[i-1];
                        end
                        // i < ins_idx remains unchanged
                    end
                end
            end
        end
    end

    // Synthesis translate off: verify mutual exclusion of operations
    // synthesis translate_off
    always @(posedge clk) begin
        if (!rst) begin
            if ((ins_valid + pop_valid + upd_valid) > 1) begin
                $display("ASSERTION FAILED in %m: Simultaneous ops asserted! ins=%b pop=%b upd=%b",
                         ins_valid, pop_valid, upd_valid);
                $finish;
            end
        end
    end
    // synthesis translate_on

endmodule