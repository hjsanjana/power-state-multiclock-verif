// Power-management and CDC cells. In a real flow most of these are library
// cells (isolation, retention, ICG, synchronizer) inserted from UPF; here they
// are behavioural so the whole power intent can be simulated and checked.

// Two-flop synchronizer for a level signal.
module pm_sync2 #(parameter logic RESET_VAL = 1'b0) (
    input  logic clk,
    input  logic rst_n,
    input  logic d,
    output logic q
);
    logic meta;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {q, meta} <= {RESET_VAL, RESET_VAL};
        else        {q, meta} <= {meta, d};
    end
endmodule

// Reset synchronizer: asserts asynchronously, releases two edges after the
// request is removed, always on a clock edge.
module pm_reset_sync (
    input  logic clk,
    input  logic arst_n,          // async: power-on reset AND NOT controller request
    output logic rst_n
);
    logic r1;
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) {rst_n, r1} <= 2'b00;
        else         {rst_n, r1} <= {r1, 1'b1};
    end
endmodule

// Latch-based integrated clock gate: the enable is captured while the clock is
// low, so the gated clock never glitches.
module pm_icg (
    input  logic clk,
    input  logic en,
    output logic gclk
);
    logic en_l;
    always_latch begin
        if (!clk) en_l = en;
    end
    assign gclk = clk & en_l;
endmodule

// Isolation cell: clamps a powered-down domain's output to a safe value.
module pm_iso #(parameter int W = 1, parameter logic [W-1:0] CLAMP = '0) (
    input  logic         iso,
    input  logic [W-1:0] d,
    output logic [W-1:0] q
);
    assign q = iso ? CLAMP : d;
endmodule

// Four-phase req/ack crossing: a level request from the source domain becomes
// a one-cycle pulse in the destination domain; `done` tells the source the
// destination has acted (ack seen back in the source domain).
module pm_req_ack (
    input  logic src_clk,
    input  logic src_rst_n,
    input  logic req,             // hold high until done, then drop
    output logic done,
    input  logic dst_clk,
    input  logic dst_rst_n,
    output logic pulse
);
    logic req_d, req_d_q, ack;
    pm_sync2 u_req (.clk(dst_clk), .rst_n(dst_rst_n), .d(req), .q(req_d));
    always_ff @(posedge dst_clk or negedge dst_rst_n) begin
        if (!dst_rst_n) req_d_q <= 1'b0;
        else            req_d_q <= req_d;
    end
    assign pulse = req_d && !req_d_q;
    assign ack   = req_d_q;
    pm_sync2 u_ack (.clk(src_clk), .rst_n(src_rst_n), .d(ack), .q(done));
endmodule

// Power-domain register. Synthesizes to an ordinary flop with async reset.
// In simulation it also models what happens to state when the supply goes:
// losing power corrupts it, and on power-up it keeps random contents unless
// reset is asserted. This is what makes missing isolation, reset or
// retention visible as wrong data instead of silently working.
module pm_pd_reg #(parameter int W = 32, parameter logic [W-1:0] INIT = '0) (
    input  logic         clk,
    input  logic         rst_n,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic         pwr_ok,        // simulation only: models losing the supply
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic         en,
    input  logic [W-1:0] d,
    output logic [W-1:0] q
);
`ifdef SYNTHESIS
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) q <= INIT;
        else if (en) q <= d;
    end
`else
    function automatic logic [W-1:0] noise();
        logic [63:0] r = {$urandom, $urandom};
        return r[W-1:0];
    endfunction
    logic pwr_prev = 1'b0;
    always @(posedge clk or negedge rst_n or pwr_ok) begin
        if (!pwr_ok)        q <= noise();      // supply gone: contents lost
        else if (!rst_n)    q <= INIT;         // reset held (also across power-up): clean state
        else if (!pwr_prev) q <= noise();      // powered up without reset: random contents
        else if (en)        q <= d;
        pwr_prev = pwr_ok;
    end
`endif
endmodule


// Output pins of a switchable domain. In silicon an unpowered domain drives
// nothing meaningful, so in simulation its outputs turn to random values while
// the supply is off (what UPF simulation calls corruption). Only an isolation
// cell keeps that from reaching powered logic. Synthesis: a wire.
module pm_pd_out #(parameter int W = 1) (
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic         clk,            // simulation only: any free-running clock of the receiver
    input  logic         pwr_ok,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [W-1:0] d,
    output logic [W-1:0] q
);
`ifdef SYNTHESIS
    assign q = d;
`else
    logic [W-1:0] junk;
    always @(posedge clk) junk <= W'({$urandom, $urandom});
    assign q = pwr_ok ? d : junk;
`endif
endmodule
