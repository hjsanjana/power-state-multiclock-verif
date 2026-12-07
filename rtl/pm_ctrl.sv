// Power controller (always-on, clk_aon) with APB registers.
//
// System power states and the only legal transitions between them:
//
//      OFF <──────────────► ON ◄──────────► A_GATED      (A clock gated, state kept)
//                          ▲  ▲
//                          │  └──────────► A_RET        (A off, context retained)
//                          │                   ▲
//                          └── ALL_RET ◄───────┘          (A and B off, both retained)
//      FAULT ──► OFF  (a power switch did not acknowledge in time)
//
// Every transition runs a fixed micro-sequence. Powering a domain down:
//   stop (quiesce) -> wait idle -> isolate -> [save] -> clock off -> reset -> power off
// Powering it up is the mirror image:
//   power on -> clock on -> release reset -> [restore] -> remove isolation -> run
// (power on waits for power-good to read low first, so it never mistakes a switch that is
// still ramping down for one that has answered).
// Each step that crosses into a domain waits for that domain's synchronized
// acknowledgement, with a timeout. A power-switch timeout puts the controller
// in FAULT; from there only OFF may be requested.
//
// Registers:
//   0x00 REQ      [2:0] target state, write starts the transition
//   0x04 STATUS   [2:0] state  [3] busy  [4] done (W1C)  [5] error (W1C)  [11:8] error code  [15:12] step
//                 error codes: 1 illegal transition, 2 request while busy, 3 power-switch timeout,
//                              4 domain did not go idle, 5 handshake timeout
//   0x08 TIMEOUT  cycles to wait for any acknowledgement (default 4000)
//   0x0C COUNT    transitions completed
//   0x10 LATENCY  cycles taken by the last transition
//   0x14 CTRL     read-only view of the control outputs {B: stop iso clk rst pwr, A: stop iso clk rst pwr}
//   0x18 ID
module pm_ctrl (
    input  logic        clk,
    input  logic        rst_n,
    // APB
    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,
    input  logic [7:0]  paddr,
    input  logic [31:0] pwdata,
    output logic [31:0] prdata,
    output logic        pready,
    output logic        pslverr,
    output logic        irq,
    // per-domain controls (index 0 = A, 1 = B)
    output logic [1:0]  pwr_en,
    output logic [1:0]  iso,
    output logic [1:0]  clk_en,
    output logic [1:0]  rst_req,
    output logic [1:0]  stop,
    output logic [1:0]  save_req,
    output logic [1:0]  restore_req,
    // synchronized acknowledgements from the domains
    input  logic [1:0]  pwr_ok_s,
    input  logic [1:0]  clk_en_ack,
    input  logic [1:0]  rst_n_ack,     // 1 = domain out of reset
    input  logic [1:0]  idle_s,
    input  logic [1:0]  save_done,
    input  logic [1:0]  restore_done,
    // observability for assertions / coverage
    output logic [2:0]  state,
    output logic [2:0]  target,
    output logic        busy
);
    typedef enum logic [2:0] {ST_ON = 3'd0, ST_A_GATED = 3'd1, ST_A_RET = 3'd2, ST_ALL_RET = 3'd3,
                              ST_OFF = 3'd4, ST_FAULT = 3'd7} pstate_e;
    typedef enum logic [3:0] {OP_END, OP_STOP1, OP_STOP0, OP_WAIT_IDLE, OP_ISO1, OP_ISO0, OP_SAVE, OP_RESTORE,
                              OP_CLK0, OP_CLK1, OP_RST1, OP_RST0, OP_PWR0, OP_PWR1} op_e;
    // sequence fragments
    typedef enum logic [2:0] {F_NONE, F_GATE, F_UNGATE, F_PD, F_PU, F_PD_FORCE} frag_e;

    // ---------------- legality and programs ----------------
    function automatic logic legal(input logic [2:0] from, input logic [2:0] to);
        case ({from, to})
            {ST_ON, ST_A_GATED}, {ST_A_GATED, ST_ON},
            {ST_ON, ST_A_RET},   {ST_A_RET, ST_ON},
            {ST_A_RET, ST_ALL_RET}, {ST_ALL_RET, ST_A_RET}, {ST_ALL_RET, ST_ON},
            {ST_ON, ST_OFF}, {ST_OFF, ST_ON}, {ST_FAULT, ST_OFF}: return 1'b1;
            default: return 1'b0;
        endcase
    endfunction

    // a transition is up to two fragments: {kind, domain, save/restore flag}
    function automatic logic [9:0] frags(input logic [2:0] from, input logic [2:0] to);
        logic [4:0] f1, f2;
        f1 = {F_NONE, 2'b00}; f2 = {F_NONE, 2'b00};
        case ({from, to})
            {ST_ON, ST_A_GATED}:     f1 = {F_GATE, 1'b0, 1'b0};
            {ST_A_GATED, ST_ON}:     f1 = {F_UNGATE, 1'b0, 1'b0};
            {ST_ON, ST_A_RET}:       f1 = {F_PD, 1'b0, 1'b1};
            {ST_A_RET, ST_ON}:       f1 = {F_PU, 1'b0, 1'b1};
            {ST_A_RET, ST_ALL_RET}:  f1 = {F_PD, 1'b1, 1'b1};
            {ST_ALL_RET, ST_A_RET}:  f1 = {F_PU, 1'b1, 1'b1};
            {ST_ALL_RET, ST_ON}:     begin f1 = {F_PU, 1'b1, 1'b1}; f2 = {F_PU, 1'b0, 1'b1}; end
            {ST_ON, ST_OFF}:         begin f1 = {F_PD, 1'b0, 1'b0}; f2 = {F_PD, 1'b1, 1'b0}; end
            {ST_OFF, ST_ON}:         begin f1 = {F_PU, 1'b1, 1'b0}; f2 = {F_PU, 1'b0, 1'b0}; end
            {ST_FAULT, ST_OFF}:      begin f1 = {F_PD_FORCE, 1'b0, 1'b0}; f2 = {F_PD_FORCE, 1'b1, 1'b0}; end
            default: ;
        endcase
        return {f1, f2};
    endfunction

    /* verilator lint_off UNUSEDSIGNAL */   // f[1] (the domain) does not change lengths or ops
    function automatic logic [3:0] frag_len(input logic [4:0] f);
        logic flag;
        flag = f[0];
        case (frag_e'(f[4:2]))
            F_GATE:     return 4'd3;
            F_UNGATE:   return 4'd2;
            F_PD:       return 4'd6 + 4'(flag);
            F_PU:       return 4'd5 + 4'(flag);
            F_PD_FORCE: return 4'd5;
            default:    return 4'd0;
        endcase
    endfunction

    function automatic op_e frag_op(input logic [4:0] f, input logic [3:0] k);
        logic flag;
        logic [3:0] j;
        flag = f[0];
        case (frag_e'(f[4:2]))
            F_GATE:   case (k) 0: return OP_STOP1; 1: return OP_WAIT_IDLE; default: return OP_CLK0; endcase
            F_UNGATE: case (k) 0: return OP_CLK1; default: return OP_STOP0; endcase
            F_PD: begin
                j = (k >= 4'd3 && !flag) ? k + 4'd1 : k;     // skip SAVE when not retaining
                case (j)
                    0: return OP_STOP1; 1: return OP_WAIT_IDLE; 2: return OP_ISO1; 3: return OP_SAVE;
                    4: return OP_CLK0;  5: return OP_RST1;      default: return OP_PWR0;
                endcase
            end
            F_PU: begin
                j = (k >= 4'd3 && !flag) ? k + 4'd1 : k;     // skip RESTORE when not retaining
                case (j)
                    0: return OP_PWR1; 1: return OP_CLK1; 2: return OP_RST0; 3: return OP_RESTORE;
                    4: return OP_ISO0; default: return OP_STOP0;
                endcase
            end
            F_PD_FORCE: case (k)
                    0: return OP_STOP1; 1: return OP_ISO1; 2: return OP_CLK0; 3: return OP_RST1;
                    default: return OP_PWR0;
                endcase
            default: return OP_END;
        endcase
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // ---------------- registers ----------------
    logic [9:0]  prog;
    logic        frag_idx;          // 0: first fragment, 1: second
    logic [3:0]  k;                 // step within fragment
    logic [3:0]  step_no;
    logic [31:0] timeout, wait_cnt, count, latency, lat_cnt;
    logic        st_done, st_err;
    logic [3:0]  err_code;
    logic        hs_phase;          // save/restore: 0 = waiting for done, 1 = waiting for done to clear

    logic [4:0] cur_frag;
    logic       dom;
    op_e        op;
    assign cur_frag = frag_idx ? prog[4:0] : prog[9:5];
    assign dom      = cur_frag[1];
    assign op       = (frag_len(cur_frag) == 0 || k >= frag_len(cur_frag)) ? OP_END : frag_op(cur_frag, k);

    // ---------------- APB ----------------
    wire apb_wr = psel && penable && pwrite;
    wire apb_rd = psel && !pwrite;
    wire addr_ok = (paddr[1:0] == 2'b00) && paddr <= 8'h18;
    assign pready  = 1'b1;
    assign pslverr = psel && penable && !addr_ok;
    assign irq     = st_done || st_err;

    always_comb begin
        prdata = '0;
        if (apb_rd) case (paddr)
            8'h00: prdata = {29'd0, target};
            8'h04: prdata = {16'd0, step_no, err_code, 2'b00, st_err, st_done, busy, state};
            8'h08: prdata = timeout;
            8'h0C: prdata = count;
            8'h10: prdata = latency;
            8'h14: prdata = {22'd0, stop[1], iso[1], clk_en[1], rst_req[1], pwr_en[1],
                             stop[0], iso[0], clk_en[0], rst_req[0], pwr_en[0]};
            8'h18: prdata = 32'h504D_0001;      // "PM" v1
            default: ;
        endcase
    end

    // condition that completes the current step
    logic step_ok;
    always_comb begin
        unique case (op)
            OP_CLK0:      step_ok = !clk_en_ack[dom];
            OP_CLK1:      step_ok = clk_en_ack[dom];
            OP_RST1:      step_ok = !rst_n_ack[dom];
            OP_RST0:      step_ok = rst_n_ack[dom];
            OP_PWR0:      step_ok = !pwr_ok_s[dom];
            OP_PWR1:      step_ok = hs_phase && pwr_ok_s[dom];
            OP_WAIT_IDLE: step_ok = idle_s[dom];
            OP_SAVE:      step_ok = hs_phase && !save_done[dom];
            OP_RESTORE:   step_ok = hs_phase && !restore_done[dom];
            default:      step_ok = 1'b1;               // STOP/ISO take effect at once
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_OFF; target <= ST_OFF; busy <= 1'b0; prog <= '0; frag_idx <= 1'b0; k <= '0; step_no <= '0;
            timeout <= 32'd4000; wait_cnt <= '0; count <= '0; latency <= '0; lat_cnt <= '0;
            st_done <= 1'b0; st_err <= 1'b0; err_code <= '0; hs_phase <= 1'b0;
            // power-on: everything off, isolated, in reset, quiesced
            pwr_en <= 2'b00; iso <= 2'b11; clk_en <= 2'b00; rst_req <= 2'b11; stop <= 2'b11;
            save_req <= 2'b00; restore_req <= 2'b00;
        end else begin
            // ---- APB writes ----
            if (apb_wr && addr_ok) begin
                case (paddr)
                    8'h00: begin
                        if (busy) begin
                            st_err <= 1'b1; err_code <= 4'd2;
                        end else if (!legal(state, pwdata[2:0])) begin
                            st_err <= 1'b1; err_code <= 4'd1; st_done <= 1'b0;
                        end else begin
                            target <= pwdata[2:0];
                            prog <= frags(state, pwdata[2:0]);
                            busy <= 1'b1; frag_idx <= 1'b0; k <= '0; step_no <= '0;
                            wait_cnt <= '0; lat_cnt <= '0; hs_phase <= 1'b0;
                            st_done <= 1'b0; st_err <= 1'b0; err_code <= '0;
                        end
                    end
                    8'h04: begin
                        if (pwdata[4]) st_done <= 1'b0;
                        if (pwdata[5]) begin st_err <= 1'b0; err_code <= '0; end
                    end
                    8'h08: if (!busy) timeout <= pwdata;
                    default: ;
                endcase
            end

            // ---- sequencer ----
            if (busy) begin
                lat_cnt <= lat_cnt + 32'd1;
                // apply the step's output (idempotent while waiting)
                unique case (op)
                    OP_STOP1:   stop[dom]    <= 1'b1;
                    OP_STOP0:   stop[dom]    <= 1'b0;
                    OP_ISO1:    iso[dom]     <= 1'b1;
                    OP_ISO0:    iso[dom]     <= 1'b0;
                    OP_CLK0:    clk_en[dom]  <= 1'b0;
                    OP_CLK1:    clk_en[dom]  <= 1'b1;
                    OP_RST1:    rst_req[dom] <= 1'b1;
                    OP_RST0:    rst_req[dom] <= 1'b0;
                    OP_PWR0:    pwr_en[dom]  <= 1'b0;
                    // Power-up first waits for power-good to read LOW: after a power-on reset in the
                    // middle of a transition the switch may still be ramping down, and its stale
                    // power-good would otherwise be taken as the answer to this request.
                    OP_PWR1:    if (!hs_phase && !pwr_ok_s[dom]) begin pwr_en[dom] <= 1'b1; hs_phase <= 1'b1; end
                    OP_SAVE: begin
                        if (!hs_phase) begin
                            save_req[dom] <= 1'b1;
                            if (save_done[dom]) begin save_req[dom] <= 1'b0; hs_phase <= 1'b1; end
                        end
                    end
                    OP_RESTORE: begin
                        if (!hs_phase) begin
                            restore_req[dom] <= 1'b1;
                            if (restore_done[dom]) begin restore_req[dom] <= 1'b0; hs_phase <= 1'b1; end
                        end
                    end
                    default: ;
                endcase

                if (op == OP_END) begin
                    if (frag_idx == 1'b0 && frag_len(prog[4:0]) != 0) begin
                        frag_idx <= 1'b1; k <= '0;
                    end else begin
                        busy <= 1'b0; state <= target; st_done <= 1'b1;
                        count <= count + 32'd1; latency <= lat_cnt;
                    end
                end else if (step_ok) begin
`ifndef SYNTHESIS
                    if ($test$plusargs("pm_trace")) $display("%t pm: dom %0d %s done", $realtime, dom, op.name());
`endif
                    k <= k + 4'd1; step_no <= step_no + 4'd1; wait_cnt <= '0; hs_phase <= 1'b0;
                end else begin
                    wait_cnt <= wait_cnt + 32'd1;
                    if (wait_cnt >= timeout) begin
                        busy <= 1'b0; st_err <= 1'b1; save_req <= '0; restore_req <= '0;
                        err_code <= (op == OP_PWR0 || op == OP_PWR1) ? 4'd3 :
                                    (op == OP_WAIT_IDLE) ? 4'd4 : 4'd5;
                        state <= ST_FAULT;
                    end
                end
            end
        end
    end
endmodule
