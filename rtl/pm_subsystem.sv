// Multi-clock subsystem with programmable power states.
//
//   clk_aon (always on) : power controller + APB registers, retention storage
//   clk_a   (domain A)  : compute, switchable, clock-gateable, retained context
//   clk_b   (domain B)  : IO, switchable, retained counter
//
//   stream in ─► [iso] ─► A ─► [iso] ─► async FIFO (always on) ─► [iso] ─► B ─► [iso] ─► stream out
//                         ▲                                                 ▲
//              ICG, reset sync, retention                         ICG, reset sync, retention
//                         └──────────── pm_ctrl (clk_aon) ──────────────────┘
//
// Every control signal crosses into its domain through a synchronizer, and
// every step the controller waits on comes back through one.
module pm_subsystem (
    input  logic        por_n,
    input  logic        clk_aon,
    input  logic        clk_a,
    input  logic        clk_b,
    // APB (clk_aon)
    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,
    input  logic [7:0]  paddr,
    input  logic [31:0] pwdata,
    output logic [31:0] prdata,
    output logic        pready,
    output logic        pslverr,
    output logic        irq,
    // power switches (platform)
    output logic        pwr_en_a,
    input  logic        pwr_ok_a,
    output logic        pwr_en_b,
    input  logic        pwr_ok_b,
    // stream in (clk_a)
    input  logic        a_in_valid,
    input  logic [31:0] a_in_data,
    output logic        a_in_ready,
    // stream out (clk_b)
    output logic        b_out_valid,
    output logic [31:0] b_out_data,
    input  logic        b_out_ready
);
    // ---------------- always-on resets (power-on reset, synchronized per clock) ----------------
    logic rst_aon_n, rst_a_aon_n, rst_b_aon_n;
    pm_reset_sync u_rs_aon (.clk(clk_aon), .arst_n(por_n), .rst_n(rst_aon_n));
    pm_reset_sync u_rs_a   (.clk(clk_a),   .arst_n(por_n), .rst_n(rst_a_aon_n));
    pm_reset_sync u_rs_b   (.clk(clk_b),   .arst_n(por_n), .rst_n(rst_b_aon_n));

    // ---------------- controller ----------------
    logic [1:0] pwr_en, iso, clk_en, rst_req, stop, save_req, restore_req;
    logic [1:0] pwr_ok_s, clk_en_ack, rst_n_ack, idle_s, save_done, restore_done;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [2:0] pm_state, pm_target; // observed by the bound assertions and coverage
    logic       pm_busy;
    /* verilator lint_on UNUSEDSIGNAL */
    pm_ctrl u_ctrl (
        .clk(clk_aon), .rst_n(rst_aon_n),
        .psel, .penable, .pwrite, .paddr, .pwdata, .prdata, .pready, .pslverr, .irq,
        .pwr_en, .iso, .clk_en, .rst_req, .stop, .save_req, .restore_req,
        .pwr_ok_s, .clk_en_ack, .rst_n_ack, .idle_s, .save_done, .restore_done,
        .state(pm_state), .target(pm_target), .busy(pm_busy)
    );
    assign pwr_en_a = pwr_en[0];
    assign pwr_en_b = pwr_en[1];

    // ---------------- per-domain infrastructure ----------------
    logic [1:0]  clk_root, rst_root_n, pwr_ok, gclk, clk_on, stop_s, dom_rst_n;
    logic [1:0]  idle_raw, idle_iso, save_pulse, restore_pulse;
    logic [63:0] ret_q [2];
    logic [63:0] ret_store [2];
    assign clk_root   = {clk_b, clk_a};
    assign rst_root_n = {rst_b_aon_n, rst_a_aon_n};
    assign pwr_ok     = {pwr_ok_b, pwr_ok_a};
    // Isolation cells clamp while the controller asks for it AND while the power-on-reset pin is low.
    // Before the always-on reset has reached the controller its iso outputs are random, and an
    // unpowered domain's pins are garbage: without this term the garbage can pass at power-on.
    logic [1:0] iso_cell;
    assign iso_cell = iso | {2{!por_n}};

    for (genvar d = 0; d < 2; d++) begin : g_dom
        // clock enable: synchronized, then a glitch-free gate
        pm_sync2 u_en (.clk(clk_root[d]), .rst_n(rst_root_n[d]), .d(clk_en[d]), .q(clk_on[d]));
        pm_icg   u_icg (.clk(clk_root[d]), .en(clk_on[d]), .gclk(gclk[d]));
        // quiesce request
        pm_sync2 u_stop (.clk(clk_root[d]), .rst_n(rst_root_n[d]), .d(stop[d]), .q(stop_s[d]));
        // domain reset: power-on reset or controller request, async assert / sync release
        pm_reset_sync u_drs (.clk(clk_root[d]), .arst_n(por_n && !rst_req[d]), .rst_n(dom_rst_n[d]));
        // save / restore handshakes; retention storage sits on the always-on supply
        pm_req_ack u_save (.src_clk(clk_aon), .src_rst_n(rst_aon_n), .req(save_req[d]), .done(save_done[d]),
                           .dst_clk(clk_root[d]), .dst_rst_n(rst_root_n[d]), .pulse(save_pulse[d]));
        pm_req_ack u_rest (.src_clk(clk_aon), .src_rst_n(rst_aon_n), .req(restore_req[d]), .done(restore_done[d]),
                           .dst_clk(clk_root[d]), .dst_rst_n(rst_root_n[d]), .pulse(restore_pulse[d]));
        always_ff @(posedge clk_root[d] or negedge rst_root_n[d]) begin
            if (!rst_root_n[d]) ret_store[d] <= '0;
            else if (save_pulse[d]) ret_store[d] <= ret_q[d];
        end
        // acknowledgements back to the controller. "Quiesced" means the stop request has reached the
        // domain AND it has drained: idle alone could be a stale reading from before the stop arrived.
        logic quiesced;
        assign quiesced = stop_s[d] && idle_raw[d];
        pm_iso #(.W(1), .CLAMP(1'b1)) u_iso_idle (.iso(iso_cell[d]), .d(quiesced), .q(idle_iso[d]));
        pm_sync2 u_ack_en  (.clk(clk_aon), .rst_n(rst_aon_n), .d(clk_on[d]),    .q(clk_en_ack[d]));
        // the domain reset is also reported back to the controller as data (lint: SYNCASYNCNET waived)
        pm_sync2 u_ack_rst (.clk(clk_aon), .rst_n(rst_aon_n), .d(dom_rst_n[d]), .q(rst_n_ack[d]));
        pm_sync2 u_ack_pwr (.clk(clk_aon), .rst_n(rst_aon_n), .d(pwr_ok[d]),    .q(pwr_ok_s[d]));
        pm_sync2 #(.RESET_VAL(1'b1)) u_ack_idle (.clk(clk_aon), .rst_n(rst_aon_n), .d(idle_iso[d]), .q(idle_s[d]));
    end

    // ---------------- domain A ----------------
    logic        a_ready_raw, a_out_valid_raw, fifo_wr, fifo_full, a_ready_dom, a_valid_dom, a_idle_dom;
    logic [31:0] a_out_data_raw, fifo_wdata, a_data_dom;
    pm_dom_a u_a (
        .gclk(gclk[0]), .rst_n(dom_rst_n[0]), .pwr_ok(pwr_ok_a), .clk_on(clk_on[0]), .stop(stop_s[0]),
        .in_valid(a_in_valid), .in_data(a_in_data), .in_ready(a_ready_dom),
        .out_valid(a_valid_dom), .out_data(a_data_dom), .fifo_full(fifo_full),
        .ret_q(ret_q[0]), .ret_d(ret_store[0]), .restore(restore_pulse[0]), .idle(a_idle_dom)
    );
    // the domain's pins carry garbage while it is unpowered (simulation model)
    pm_pd_out #(.W(35)) u_pins_a (.clk(clk_a), .pwr_ok(pwr_ok_a), .d({a_idle_dom, a_ready_dom, a_valid_dom, a_data_dom}),
                                  .q({idle_raw[0], a_ready_raw, a_out_valid_raw, a_out_data_raw}));
    pm_iso #(.W(1))  u_iso_a_rdy  (.iso(iso_cell[0]), .d(a_ready_raw),     .q(a_in_ready));
    pm_iso #(.W(1))  u_iso_a_wr   (.iso(iso_cell[0]), .d(a_out_valid_raw), .q(fifo_wr));
    pm_iso #(.W(32)) u_iso_a_data (.iso(iso_cell[0]), .d(a_out_data_raw),  .q(fifo_wdata));

    // ---------------- always-on FIFO ----------------
    logic        fifo_rd, fifo_empty;
    logic [31:0] fifo_rdata;
    pm_async_fifo #(.W(32), .AW(4)) u_fifo (
        .wclk(clk_a), .wrst_n(rst_a_aon_n), .wr_en(fifo_wr), .wdata(fifo_wdata), .full(fifo_full),
        .rclk(clk_b), .rrst_n(rst_b_aon_n), .rd_en(fifo_rd), .rdata(fifo_rdata), .empty(fifo_empty)
    );

    // ---------------- domain B ----------------
    logic        b_rd_raw, b_out_valid_raw, b_rd_dom, b_valid_dom, b_idle_dom;
    logic [31:0] b_out_data_raw, b_data_dom;
    pm_dom_b u_b (
        .gclk(gclk[1]), .rst_n(dom_rst_n[1]), .pwr_ok(pwr_ok_b), .clk_on(clk_on[1]), .stop(stop_s[1]),
        .fifo_empty, .fifo_rdata, .fifo_rd(b_rd_dom),
        .out_valid(b_valid_dom), .out_data(b_data_dom), .out_ready(b_out_ready),
        .ret_q(ret_q[1]), .ret_d(ret_store[1]), .restore(restore_pulse[1]), .idle(b_idle_dom)
    );
    pm_pd_out #(.W(35)) u_pins_b (.clk(clk_b), .pwr_ok(pwr_ok_b), .d({b_idle_dom, b_rd_dom, b_valid_dom, b_data_dom}),
                                  .q({idle_raw[1], b_rd_raw, b_out_valid_raw, b_out_data_raw}));
    pm_iso #(.W(1))  u_iso_b_rd   (.iso(iso_cell[1]), .d(b_rd_raw),        .q(fifo_rd));
    pm_iso #(.W(1))  u_iso_b_vld  (.iso(iso_cell[1]), .d(b_out_valid_raw), .q(b_out_valid));
    pm_iso #(.W(32)) u_iso_b_data (.iso(iso_cell[1]), .d(b_out_data_raw),  .q(b_out_data));
endmodule
