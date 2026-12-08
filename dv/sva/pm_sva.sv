// Power-intent, CDC and reset-sequencing assertions, bound into pm_subsystem
// (power sequencing, isolation, reset, clocks) and pm_async_fifo (pointers).
// These are the rules a UPF-aware flow would check; here they are written out
// so a simulator without power-aware support can still enforce them.

module pm_sva (
    input logic        por_n,
    input logic        clk_aon,
    input logic        rst_aon_n,
    input logic [1:0]  clk_root,
    input logic [1:0]  rst_root_n,
    input logic [1:0]  gclk,
    input logic [1:0]  pwr_ok,          // raw supply state
    input logic [1:0]  pwr_en,
    input logic [1:0]  iso,
    input logic [1:0]  clk_en,
    input logic [1:0]  rst_req,
    input logic [1:0]  stop,
    input logic [1:0]  save_req,
    input logic [1:0]  restore_req,
    input logic [1:0]  save_done,
    input logic [1:0]  restore_done,
    input logic [1:0]  pwr_ok_s,
    input logic [1:0]  clk_en_ack,
    input logic [1:0]  rst_n_ack,
    input logic [1:0]  idle_s,
    input logic [1:0]  dom_rst_n,
    input logic [2:0]  pm_state,
    input logic [2:0]  pm_target,
    input logic        pm_busy,
    input logic        fifo_wr,
    input logic        fifo_full,
    input logic        fifo_rd,
    input logic        fifo_empty,
    input logic        a_in_ready,
    input logic        b_out_valid,
    input logic [1:0]  clk_on,          // clock enable as the domain's ICG sees it
    input logic [1:0]  stop_s           // stop request as the domain sees it
);
    localparam logic [2:0] ON = 0, A_GATED = 1, A_RET = 2, ALL_RET = 3, OFF = 4, FAULT = 7;

    function automatic logic legal(logic [2:0] f, logic [2:0] t);
        return (f == ON && t == A_GATED) || (f == A_GATED && t == ON) || (f == ON && t == A_RET) ||
               (f == A_RET && t == ON) || (f == A_RET && t == ALL_RET) || (f == ALL_RET && t == A_RET) ||
               (f == ALL_RET && t == ON) || (f == ON && t == OFF) || (f == OFF && t == ON) ||
               (f == FAULT && t == OFF) || (t == FAULT);           // a timeout may fault any transition
    endfunction

    // ---------------- power-on ----------------
    // Not disabled by any reset: from time zero, before the always-on reset has reached the
    // controller, the isolation cells must already keep unpowered domains' garbage in.
    a_clamped_during_por_a: assert property (@(posedge clk_root[0]) !por_n |-> !fifo_wr && !a_in_ready)
        else $error("domain A signal escaped isolation during power-on reset");
    a_clamped_during_por_b: assert property (@(posedge clk_root[1]) !por_n |-> !fifo_rd && !b_out_valid)
        else $error("domain B signal escaped isolation during power-on reset");

    // ---------------- system state machine ----------------
    a_legal_transition: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
        $changed(pm_state) |-> legal($past(pm_state), pm_state));
    a_state_changes_only_at_end: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
        $changed(pm_state) |-> $past(pm_busy) && !pm_busy);

    for (genvar d = 0; d < 2; d++) begin : g_d
        // Sequencing invariant: a domain's clock is gated only while it is stopped or isolated
        // (gate = stop, wait quiesced, clock off; ungate = clock on, then release stop). Because of
        // it, the domain's own `clk_on` term in its READY is a second line of defence that the
        // system never needs (the ready-ignores-gate mutant cannot be observed; see README).
        a_gated_domain_is_stopped: assert property (@(posedge clk_root[d]) disable iff (!rst_root_n[d])
            !clk_on[d] |-> stop_s[d] || iso[d]);
        // retention bookkeeping: was the context saved before power went, and restored after it came back?
        logic saved, need_restore;
        always_ff @(posedge clk_aon or negedge rst_aon_n) begin
            if (!rst_aon_n) begin
                saved <= 1'b0; need_restore <= 1'b0;
            end else begin
                if ($rose(save_done[d])) saved <= 1'b1;
                if ($rose(pwr_en[d])) saved <= 1'b0;
                if ($fell(pwr_en[d])) need_restore <= saved;
                if ($rose(restore_done[d])) need_restore <= 1'b0;
                if (pm_state == OFF) need_restore <= 1'b0;      // reaching OFF discards retention
            end
        end
        logic retain_target;
        assign retain_target = (d == 0) ? (pm_target == A_RET || pm_target == ALL_RET) : (pm_target == ALL_RET);

        // ---- power-down order: quiesce, isolate, [save], clock off, reset, power off ----
        a_off_is_safe: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            !pwr_en[d] |-> iso[d] && rst_req[d] && !clk_en[d]);
        a_quiesced_before_isolation: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $rose(iso[d]) && pm_state != FAULT |-> stop[d] && idle_s[d]);
        a_saved_before_power_off: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $fell(pwr_en[d]) && retain_target |-> saved);
        a_isolated_before_save: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $rose(save_req[d]) |-> iso[d] && clk_en_ack[d] && pwr_ok_s[d]);

        // ---- power-up order: power, clock, release reset, [restore], remove isolation ----
        a_clock_needs_power: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $rose(clk_en[d]) |-> pwr_ok_s[d]);
        a_reset_release_needs_clock: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $fell(rst_req[d]) |-> pwr_ok_s[d] && clk_en_ack[d]);
        a_restore_after_reset: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $rose(restore_req[d]) |-> rst_n_ack[d] && clk_en_ack[d] && iso[d]);
        a_iso_release_needs_live_domain: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $fell(iso[d]) |-> pwr_ok_s[d] && rst_n_ack[d] && clk_en_ack[d] && !need_restore);

        // ---- handshakes hold until acknowledged ----
        a_save_req_held: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            save_req[d] && !save_done[d] && pm_busy |=> save_req[d]);
        a_restore_req_held: assert property (@(posedge clk_aon) disable iff (!rst_aon_n)
            restore_req[d] && !restore_done[d] && pm_busy |=> restore_req[d]);

        // ---- clocks and resets inside the domain ----
        // Edges are time-stamped and compared at the following falling root edge, so the check does
        // not depend on the order in which same-time processes run.
        realtime t_root_rise, t_g_rise, t_rst_rise;
        logic    g_rose, rst_rose;
        always @(posedge clk_root[d]) begin t_root_rise = $realtime; g_rose = 1'b0; rst_rose = 1'b0; end
        always @(posedge gclk[d]) begin
            t_g_rise = $realtime; g_rose = 1'b1;
            a_no_clock_without_power: assert (pwr_ok[d])
                else $error("pm_sva: clock edge in domain %0d while its supply is off", d);
        end
        always @(posedge dom_rst_n[d]) begin t_rst_rise = $realtime; rst_rose = 1'b1; end
        always @(negedge gclk[d]) begin
            a_gclk_falls_with_root: assert (!clk_root[d])
                else $error("pm_sva: gated clock %0d fell while the root clock was high (glitch)", d);
        end
        always @(negedge clk_root[d]) begin
            if (g_rose) a_gclk_rises_with_root: assert (t_g_rise == t_root_rise)
                else $error("pm_sva: gated clock %0d rose away from a root clock edge (glitch)", d);
            if (rst_rose) a_reset_release_synchronous: assert (t_rst_rise == t_root_rise)
                else $error("pm_sva: domain %0d reset released asynchronously", d);
        end

        // ---- covers ----
        c_saved_and_restored: cover property (@(posedge clk_aon) disable iff (!rst_aon_n)
            $rose(restore_done[d]));
        c_quiesce_wait: cover property (@(posedge clk_aon) disable iff (!rst_aon_n)
            stop[d] && !idle_s[d] && pm_busy);
    end

    // ---------------- isolation clamps and FIFO use ----------------
    a_iso_a_clamps: assert property (@(posedge clk_root[0]) disable iff (!rst_root_n[0])
        iso[0] |-> !fifo_wr && !a_in_ready);
    a_iso_b_clamps: assert property (@(posedge clk_root[1]) disable iff (!rst_root_n[1])
        iso[1] |-> !fifo_rd && !b_out_valid);
    a_no_write_when_full: assert property (@(posedge clk_root[0]) disable iff (!rst_root_n[0])
        fifo_wr |-> !fifo_full);
    a_no_read_when_empty: assert property (@(posedge clk_root[1]) disable iff (!rst_root_n[1])
        fifo_rd |-> !fifo_empty);

    c_fault: cover property (@(posedge clk_aon) disable iff (!rst_aon_n) pm_state == FAULT);
    c_write_blocked_full: cover property (@(posedge clk_root[0]) disable iff (!rst_root_n[0]) fifo_full);
endmodule


module pm_fifo_sva #(parameter int AW = 4) (
    input logic        wclk,
    input logic        wrst_n,
    input logic [AW:0] wgray,
    input logic        rclk,
    input logic        rrst_n,
    input logic [AW:0] rgray
);
    // Gray pointers: one bit changes per update, so a synchronizer can never
    // capture a value that was not a real pointer.
    a_wgray_one_bit: assert property (@(posedge wclk) disable iff (!wrst_n)
        $changed(wgray) |-> $onehot(wgray ^ $past(wgray)));
    a_rgray_one_bit: assert property (@(posedge rclk) disable iff (!rrst_n)
        $changed(rgray) |-> $onehot(rgray ^ $past(rgray)));
endmodule
