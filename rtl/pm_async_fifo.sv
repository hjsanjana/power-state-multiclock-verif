// Gray-pointer asynchronous FIFO on the always-on supply, between the compute
// domain (write, clk_a) and the IO domain (read, clk_b). Because it is always
// on, data already in it survives either domain powering down; isolation on
// the domains' outputs keeps a powered-down domain from writing or popping.
module pm_async_fifo #(
    parameter int W = 32,
    parameter int AW = 4                     // 16 entries
) (
    input  logic         wclk,
    input  logic         wrst_n,
    input  logic         wr_en,
    input  logic [W-1:0] wdata,
    output logic         full,
    input  logic         rclk,
    input  logic         rrst_n,
    input  logic         rd_en,
    output logic [W-1:0] rdata,
    output logic         empty
);
    logic [W-1:0] mem [1 << AW];
    logic [AW:0] wbin, wgray, rbin, rgray;
    logic [AW:0] wq1_rgray, wq2_rgray, rq1_wgray, rq2_wgray;
    logic [AW:0] wbin_n, rbin_n;

    function automatic logic [AW:0] bin2gray(logic [AW:0] b);
        return b ^ (b >> 1);
    endfunction

    // ---------------- write side ----------------
    assign wbin_n = wbin + (AW+1)'(wr_en && !full);
    always_ff @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin <= '0; wgray <= '0;
        end else begin
            wbin <= wbin_n;
            wgray <= bin2gray(wbin_n);
        end
    end
    always_ff @(posedge wclk) if (wr_en && !full) mem[wbin[AW-1:0]] <= wdata;
    always_ff @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) {wq2_rgray, wq1_rgray} <= '0;
        else         {wq2_rgray, wq1_rgray} <= {wq1_rgray, rgray};
    end
    assign full = (wgray == {~wq2_rgray[AW:AW-1], wq2_rgray[AW-2:0]});

    // ---------------- read side ----------------
    assign rbin_n = rbin + (AW+1)'(rd_en && !empty);
    always_ff @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rbin <= '0; rgray <= '0;
        end else begin
            rbin <= rbin_n;
            rgray <= bin2gray(rbin_n);
        end
    end
    always_ff @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) {rq2_wgray, rq1_wgray} <= '0;
        else         {rq2_wgray, rq1_wgray} <= {rq1_wgray, wgray};
    end
    assign empty = (rgray == rq2_wgray);
    assign rdata = mem[rbin[AW-1:0]];
endmodule
