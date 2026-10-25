module reset_sync (
    input  wire clk,
    input  wire btn_rst_n,
    output wire rst
);

    reg ff1, ff2;

    // Async preset (btn_rst_n = 0 drives both FFs to 1 immediately).
    // Sync release: when btn_rst_n = 1, 0 propagates through in 2 cycles.
    always @(posedge clk or negedge btn_rst_n) begin
        if (!btn_rst_n) begin
            ff1 <= 1'b1;
            ff2 <= 1'b1;
        end else begin
            ff1 <= 1'b0;
            ff2 <= ff1;
        end
    end

    assign rst = ff2;

endmodule
