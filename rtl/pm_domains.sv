// The two switchable power domains. All state lives in pm_pd_reg so that
// simulation models losing it when the supply is cut.

// Domain A (clk_a): compute. Each input word is mixed with a running context
// (ctx, seq), so the output stream depends on everything seen since reset:
// losing the context without retention changes every later output.
module pm_dom_a (
    input  logic        gclk,
    input  logic        rst_n,
    input  logic        pwr_ok,
    input  logic        clk_on,       // the clock gate is open this cycle
    input  logic        stop,         // quiesce: accept nothing new, drain the output register
    input  logic        in_valid,
    input  logic [31:0] in_data,
    output logic        in_ready,
    output logic        out_valid,
    output logic [31:0] out_data,
    input  logic        fifo_full,
    output logic [63:0] ret_q,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [63:0] ret_d,        // 48 bits used
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic        restore,
    output logic        idle
);
    logic [31:0] ctx, ctx_n, y;
    logic [15:0] seq, seq_n;
    logic        ov, ov_n;
    logic [31:0] od, od_n;
    logic        accept, push;

    // Handshakes are qualified with clk_on: when the gate closes, a word the
    // source thinks was taken (or the FIFO thinks was written) would otherwise
    // be lost or duplicated, because this logic sees no clock edge.
    assign push     = ov && !fifo_full && clk_on;
    assign in_ready = clk_on && !stop && (!ov || !fifo_full);
    assign accept   = in_valid && in_ready;
    assign y        = (in_data ^ ctx) + (32'(seq) * 32'h9E37_79B1);

    always_comb begin
        ctx_n = ctx; seq_n = seq; ov_n = ov; od_n = od;
        if (restore) begin
            ctx_n = ret_d[31:0];
            seq_n = ret_d[47:32];
        end else begin
            if (push) ov_n = 1'b0;
            if (accept) begin
                ctx_n = {ctx[26:0], ctx[31:27]} ^ in_data ^ 32'(seq);
                seq_n = seq + 16'd1;
                ov_n  = 1'b1;
                od_n  = y;
            end
        end
    end

    pm_pd_reg #(.W(32), .INIT(32'h1234_5678)) r_ctx (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(ctx_n), .q(ctx));
    pm_pd_reg #(.W(16), .INIT(16'd0))         r_seq (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(seq_n), .q(seq));
    pm_pd_reg #(.W(1),  .INIT(1'b0))          r_ov  (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(ov_n),  .q(ov));
    pm_pd_reg #(.W(32), .INIT(32'd0))         r_od  (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(od_n),  .q(od));

    assign out_valid = push;                    // write only when the FIFO has room
    assign out_data  = od;
    assign ret_q     = {16'd0, seq, ctx};
    assign idle      = !ov;
endmodule


// Domain B (clk_b): IO. Pops the FIFO and adds a running count, so its
// outputs also depend on retained state.
module pm_dom_b (
    input  logic        gclk,
    input  logic        rst_n,
    input  logic        pwr_ok,
    input  logic        clk_on,
    input  logic        stop,
    input  logic        fifo_empty,
    input  logic [31:0] fifo_rdata,
    output logic        fifo_rd,
    output logic        out_valid,
    output logic [31:0] out_data,
    input  logic        out_ready,
    output logic [63:0] ret_q,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [63:0] ret_d,        // 32 bits used
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic        restore,
    output logic        idle
);
    logic [31:0] cnt, cnt_n, od, od_n;
    logic        ov, ov_n, take;

    assign take    = ov && out_ready && clk_on;
    assign fifo_rd = clk_on && !stop && !fifo_empty && (!ov || take);

    always_comb begin
        cnt_n = cnt; ov_n = ov; od_n = od;
        if (restore) begin
            cnt_n = ret_d[31:0];
        end else begin
            if (take) ov_n = 1'b0;
            if (fifo_rd) begin
                od_n  = fifo_rdata + cnt;
                cnt_n = cnt + 32'd1;
                ov_n  = 1'b1;
            end
        end
    end

    pm_pd_reg #(.W(32), .INIT(32'd0)) r_cnt (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(cnt_n), .q(cnt));
    pm_pd_reg #(.W(1),  .INIT(1'b0))  r_ov  (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(ov_n),  .q(ov));
    pm_pd_reg #(.W(32), .INIT(32'd0)) r_od  (.clk(gclk), .rst_n, .pwr_ok, .en(1'b1), .d(od_n),  .q(od));

    assign out_valid = ov && clk_on;
    assign out_data  = od;
    assign ret_q     = {32'd0, cnt};
    assign idle      = !ov;
endmodule
