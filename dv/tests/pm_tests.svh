// Tests. Every test boots from power-on reset (the subsystem comes up OFF),
// requests ON, runs traffic through both domains while it changes power
// states, then returns to ON, drains, and checks that every word that went in
// came out correctly transformed.

class pm_base_test extends uvm_test;
    `uvm_component_utils(pm_base_test)
    pm_env env;
    pm_cfg cfg;
    localparam int ON = 0, A_GATED = 1, A_RET = 2, ALL_RET = 3, OFF = 4, FAULT = 7;
    localparam bit [7:0] R_REQ = 8'h00, R_STATUS = 8'h04, R_TIMEOUT = 8'h08, R_COUNT = 8'h0C, R_LAT = 8'h10;
    int state = OFF;
    int unsigned transitions, rejected;
    realtime lat_sum[string];
    int unsigned lat_n[string];

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function string sname(int s);
        case (s)
            ON: return "ON"; A_GATED: return "A_GATED"; A_RET: return "A_RET"; ALL_RET: return "ALL_RET";
            OFF: return "OFF"; FAULT: return "FAULT"; default: return $sformatf("S%0d", s);
        endcase
    endfunction

    function bit legal(int f, int t);
        return (f == ON && (t == A_GATED || t == A_RET || t == OFF)) || (f == A_GATED && t == ON) ||
               (f == A_RET && (t == ON || t == ALL_RET)) || (f == ALL_RET && (t == A_RET || t == ON)) ||
               (f == OFF && t == ON) || (f == FAULT && t == OFF);
    endfunction

    // per-test knobs
    virtual function void configure(pm_cfg c);
        c.period_a   = 3.0 + $urandom_range(0, 900) / 100.0;                       // 3-12 ns
        c.period_b   = c.period_a * (0.4 + $urandom_range(0, 2100) / 1000.0);       // ratio 0.4-2.5
        c.period_aon = 10.0 + $urandom_range(0, 3000) / 100.0;                     // 10-40 ns
    endfunction

    function void build_phase(uvm_phase phase);
        cfg = pm_cfg::type_id::create("cfg");
        configure(cfg);
        cfg.apply_plusargs();
        uvm_config_db#(pm_cfg)::set(this, "env", "cfg", cfg);
        env = pm_env::type_id::create("env", this);
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
        env.clk_vif.period_aon = cfg.period_aon;
        env.clk_vif.period_a   = cfg.period_a;
        env.clk_vif.period_b   = cfg.period_b;
        env.clk_vif.jitter_pct = cfg.jitter_pct;
        env.pwr_vif.ramp_min   = cfg.ramp_min;
        env.pwr_vif.ramp_max   = cfg.ramp_max;
        `uvm_info("CFG", cfg.convert2string(), UVM_NONE)
    endfunction

    // ---------------- helpers ----------------
    task aon_cycles(int n);
        repeat (n) @(posedge env.clk_vif.clk_aon);
    endtask

    task por();
        env.clk_vif.por_n = 0;
        aon_cycles(4);
        env.clk_vif.por_n = 1;
        aon_cycles(4);
        state = OFF;
    endtask

    // Write REQ, wait for the controller to finish, return the STATUS error code.
    task request(int target, output int err, input int max_wait_us = 400);
        bit [31:0] st, lat;
        string     k;
        realtime   t0;
        t0 = $realtime;
        env.apb.write(R_REQ, target);
        do begin
            aon_cycles(3);
            env.apb.read(R_STATUS, st);
            if ($realtime - t0 > max_wait_us * 1000.0) `uvm_fatal("PM", $sformatf("transition to %s never finished", sname(target)))
        end while (st[3]);
        err = st[5] ? int'(st[11:8]) : 0;
        env.apb.write(R_STATUS, 32'h30);                    // clear done / error
        if (int'(st[2:0]) != (err == 0 ? target : (err == 1 || err == 2) ? state : FAULT))
            `uvm_error("PM", $sformatf("after request %s -> %s (error %0d): state is %s",
                                       sname(state), sname(target), err, sname(st[2:0])))
        if (err == 0) begin
            k = $sformatf("%s>%s", sname(state), sname(target));
            env.apb.read(R_LAT, lat);
            if (!lat_sum.exists(k)) begin lat_sum[k] = 0; lat_n[k] = 0; end
            lat_sum[k] += lat * cfg.period_aon;
            lat_n[k]++;
        end
    endtask

    // A legal transition that must succeed.
    task go(int target);
        int err;
        int from = state;
        if (target == A_GATED && env.sb.expected.size() > 0) env.cov.hit("clock gated with words in flight");
        request(target, err);
        if (err != 0) `uvm_error("PM", $sformatf("%s -> %s failed with error %0d", sname(from), sname(target), err))
        else begin
            state = target;
            transitions++;
            env.cov.hit({"transition ", sname(from), ">", sname(target)});
            // powered down without retention: the reference model loses that state too
            if (target == OFF) begin env.sb.reset_a(); env.sb.reset_b(); end
        end
    endtask

    // An illegal transition that must be rejected without any effect.
    task reject(int target);
        int err;
        request(target, err);
        if (err != 1) `uvm_error("PM", $sformatf("illegal %s -> %s gave error %0d, expected 1", sname(state), sname(target), err))
        else begin rejected++; env.cov.hit("illegal request rejected"); end
    endtask

    function int random_legal_target();
        int c[$];
        for (int t = 0; t <= 4; t++) if (legal(state, t)) c.push_back(t);
        return c[$urandom_range(c.size() - 1)];
    endfunction

    function int random_illegal_target();
        int c[$];
        for (int t = 0; t <= 7; t++) if (!legal(state, t) && t != state) c.push_back(t);
        return c[$urandom_range(c.size() - 1)];
    endfunction

    task traffic(bit on); env.a_drv.enabled = on; endtask

    task run_for(real ns); #(ns * 1.0ns); endtask

    // back to ON, stop the source, wait until everything sent has come out
    task drain_and_check();
        realtime t0;
        if (state == FAULT) go(OFF);
        if (state == OFF) go(ON);
        if (state == A_GATED || state == A_RET) go(ON);
        if (state == ALL_RET) go(ON);
        traffic(0);
        t0 = $realtime;
        while (env.sb.expected.size() > 0 && $realtime - t0 < 200_000.0) run_for(100);
        if (env.sb.expected.size() > 0)
            `uvm_error("PM", $sformatf("%0d words never came out", env.sb.expected.size()))
    endtask

    virtual task body();
    endtask

    task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        if (cfg.period_a < cfg.period_b) env.cov.hit("clk_a faster than clk_b");
        else env.cov.hit("clk_b faster than clk_a");
        if (cfg.period_aon > cfg.period_a && cfg.period_aon > cfg.period_b) env.cov.hit("clk_aon slower than both");
        por();
        go(ON);
        traffic(1);
        body();
        drain_and_check();
        phase.drop_objection(this);
    endtask

    function void report_phase(uvm_phase phase);
        uvm_report_server rs = uvm_report_server::get_server();
        string s = "";
        foreach (lat_sum[k]) s = {s, $sformatf("\n    %-18s %0d x, mean %.0f ns", k, lat_n[k], lat_sum[k] / lat_n[k])};
        `uvm_info("PM", $sformatf("%0d transitions, %0d illegal requests rejected, %0d words in, %0d out; latency:%s",
                                  transitions, rejected, env.a_drv.accepted, env.b_mon.received, s), UVM_NONE)
        if (env.sb.matched == 0) `uvm_error("PM", "no words were checked")
        if (rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL) == 0)
            `uvm_info("RESULT", "TEST PASSED", UVM_NONE)
        else
            `uvm_info("RESULT", "TEST FAILED", UVM_NONE)
    endfunction
endclass


// Every legal transition at least once, with traffic in between.
class pm_smoke_test extends pm_base_test;
    `uvm_component_utils(pm_smoke_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
        int seq[] = '{A_GATED, ON, A_RET, ON, A_RET, ALL_RET, A_RET, ALL_RET, ON, OFF, ON};
        bit done_states[int];
        int n_pairs = 0;
        foreach (seq[i]) begin
            run_for(300 + $urandom_range(700));
            go(seq[i]);
            // the first time in each state, every illegal request (including the undefined codes) must be refused
            if (!done_states.exists(state)) begin
                done_states[state] = 1;
                for (int t = 0; t <= 7; t++) if (!legal(state, t) && t != state) begin reject(t); n_pairs++; end
            end
        end
        if (done_states.size() == 5) env.cov.hit("every illegal request refused in every state");
        `uvm_info("PM", $sformatf("%0d illegal (state, request) pairs refused", n_pairs), UVM_LOW)
        run_for(1000);
    endtask
endclass


// Random walk over the state graph with deliberately illegal requests mixed in.
class pm_random_test extends pm_base_test;
    `uvm_component_utils(pm_random_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
        repeat (cfg.n_transitions) begin
            run_for($urandom_range(50, 1500));
            if ($urandom_range(99) < cfg.illegal_pct) reject(random_illegal_target());
            else go(random_legal_target());
        end
    endtask
endclass


// Retention round trips under heavy traffic: the context must survive.
class pm_retention_test extends pm_base_test;
    `uvm_component_utils(pm_retention_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void configure(pm_cfg c);
        super.configure(c);
        c.a_valid_pct = 90;
        c.b_ready_pct = 80;
    endfunction
    task body();
        repeat (6) begin
            go(A_RET); run_for(200);
            go(ALL_RET); run_for(200);
            if ($urandom_range(1)) begin go(A_RET); run_for(200); go(ON); end
            else go(ON);
            run_for(500);
        end
    endtask
endclass


// Clock gating while the FIFO is full and the source is pushing: the
// handshakes on a gated domain must not lose or duplicate words.
class pm_gating_test extends pm_base_test;
    `uvm_component_utils(pm_gating_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void configure(pm_cfg c);
        super.configure(c);
        c.a_valid_pct = 95;
        c.b_ready_pct = 15;              // slow sink: the FIFO fills and A stalls on it
    endfunction
    task body();
        repeat (40) begin
            go(A_GATED);
            run_for($urandom_range(20, 300));
            go(ON);
            run_for($urandom_range(20, 300));
        end
    endtask
endclass


// A power switch that never acknowledges: the controller must time out into
// FAULT, accept only OFF from there, and recover through a cold boot.
class pm_fault_test extends pm_base_test;
    `uvm_component_utils(pm_fault_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task quiet();                         // no data in flight before breaking a switch
        traffic(0);
        while (env.sb.expected.size() > 0) run_for(100);
        run_for(200);
    endtask
    task fault_case(int target, bit dom_b);
        int err;
        if (dom_b) env.pwr_vif.stuck_b = 1; else env.pwr_vif.stuck_a = 1;
        request(target, err);
        if (err != 3) `uvm_error("PM", $sformatf("stuck switch: expected error 3, got %0d", err))
        else env.cov.hit("power-switch timeout -> FAULT");
        state = FAULT;
        reject(ON);                       // only OFF is allowed from FAULT
        env.pwr_vif.stuck_a = 0; env.pwr_vif.stuck_b = 0;
        go(OFF);                          // forced power-down; all context is gone
        go(ON);
        traffic(1);
        run_for(2000);
    endtask
    task body();
        bit [31:0] t;
        env.apb.write(R_TIMEOUT, 600);
        env.apb.read(R_TIMEOUT, t);
        if (t != 600) `uvm_error("PM", "TIMEOUT register did not take")
        run_for(1000);
        quiet();
        fault_case(A_RET, 0);             // A's switch never turns off
        quiet();
        go(A_RET); go(ALL_RET);
        fault_case(A_RET, 1);             // B's switch never turns back on
    endtask
endclass


// Requests while a transition is running are refused; the running one completes.
class pm_busy_test extends pm_base_test;
    `uvm_component_utils(pm_busy_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
        repeat (8) begin
            int target;
            bit [31:0] st;
            run_for(300);
            if (state == A_GATED) begin go(ON); continue; end      // ungating is too quick to interrupt
            do target = random_legal_target(); while (target == A_GATED);
            env.apb.write(R_REQ, target);
            env.apb.write(R_REQ, random_legal_target());          // while busy
            env.apb.read(R_STATUS, st);
            if (!(st[5] && st[11:8] == 2)) `uvm_error("PM", $sformatf("second request not refused: %08h", st))
            else env.cov.hit("request while busy rejected");
            do begin aon_cycles(3); env.apb.read(R_STATUS, st); end while (st[3]);
            env.apb.write(R_STATUS, 32'h30);
            if (st[2:0] != target) `uvm_error("PM", "first transition did not complete")
            else begin
                env.cov.hit({"transition ", sname(state), ">", sname(target)});
                if (target == OFF) begin env.sb.reset_a(); env.sb.reset_b(); end
                state = target; transitions++;
            end
        end
    endtask
endclass


// Power-on reset in the middle of transitions and traffic.
class pm_por_test extends pm_base_test;
    `uvm_component_utils(pm_por_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
        bit [31:0] st;
        repeat (5) begin
            run_for(500);
            env.apb.write(R_REQ, random_legal_target());
            aon_cycles($urandom_range(2, 12));
            env.apb.read(R_STATUS, st);
            if (st[3]) env.cov.hit("power-on reset during a transition");
            por();
            env.sb.flush();
            env.apb.read(R_STATUS, st);
            if (st[2:0] != OFF || st[3]) `uvm_error("PM", $sformatf("after power-on reset STATUS = %08h", st))
            go(ON);
            run_for(800);
            go(random_legal_target());
        end
        // Directed: power-on reset drops the switch enables, and the switches take 300-400 ns to
        // finish turning off. Ask for ON at once: the controller must wait for power-good to fall
        // before it re-enables the switch, or it trusts a power-good that is about to disappear.
        repeat (3) begin
            if (state != ON) go(ON);
            run_for(300);
            env.pwr_vif.ramp_min = 300.0;
            env.pwr_vif.ramp_max = 400.0;
            por();
            env.sb.flush();
            if (env.pwr_vif.pwr_ok_a === 1'b1) env.cov.hit("power-up while the switch is still ramping down");
            go(ON);
            env.pwr_vif.ramp_min = cfg.ramp_min;
            env.pwr_vif.ramp_max = cfg.ramp_max;
            run_for(800);
        end
    endtask
endclass


// Quiesce race: a slow domain clock, a fast controller clock and a half-busy
// source maximise the chance that the controller reads a stale "idle" from
// before its stop request reached the domain.
class pm_quiesce_test extends pm_base_test;
    `uvm_component_utils(pm_quiesce_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void configure(pm_cfg c);
        c.period_aon = 10.0 + $urandom_range(0, 200) / 100.0;
        c.period_a   = 12.0 + $urandom_range(0, 600) / 100.0;
        c.period_b   = 4.0;
        c.a_valid_pct = 35 + $urandom_range(0, 30);
        c.b_ready_pct = 100;
    endfunction
    task body();
        repeat (60) begin
            run_for($urandom_range(20, 200));
            go(A_GATED);
            run_for($urandom_range(20, 100));
            go(ON);
            if ($urandom_range(3) == 0) begin
                run_for($urandom_range(20, 200));
                go(A_RET);
                go(ON);
            end
        end
    endtask
endclass
