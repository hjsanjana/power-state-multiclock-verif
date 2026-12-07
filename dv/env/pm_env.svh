// UVM environment: APB register agent, stream driver (clk_a) and collector
// (clk_b), a scoreboard with a reference model of both domains' state, and a
// power-transition coverage collector.

class pm_cfg extends uvm_object;
    `uvm_object_utils(pm_cfg)
    real         period_aon = 20.0, period_a = 5.0, period_b = 8.0;
    int unsigned jitter_pct = 2;
    int unsigned a_valid_pct = 60;          // chance per cycle that the source offers a word
    int unsigned b_ready_pct = 60;          // chance per cycle that the sink takes one
    int unsigned n_transitions = 30;
    int unsigned illegal_pct = 20;          // random test: share of deliberately illegal requests
    real         ramp_min = 30.0, ramp_max = 400.0;
    function new(string name = "pm_cfg"); super.new(name); endfunction
    function void apply_plusargs();
        void'($value$plusargs("n_transitions=%d", n_transitions));
        void'($value$plusargs("a_valid_pct=%d", a_valid_pct));
        void'($value$plusargs("b_ready_pct=%d", b_ready_pct));
    endfunction
    function string convert2string();
        return $sformatf("clk_aon %.2f ns, clk_a %.2f ns, clk_b %.2f ns (a:b ratio %.2f), ramp %.0f-%.0f ns, %0d transitions",
                         period_aon, period_a, period_b, period_b / period_a, ramp_min, ramp_max, n_transitions);
    endfunction
endclass


class pm_word extends uvm_sequence_item;
    `uvm_object_utils(pm_word)
    bit [31:0] data;
    realtime   t;
    function new(string name = "pm_word"); super.new(name); endfunction
endclass


// ---------------------------------------------------------------- APB
class pm_apb extends uvm_component;
    `uvm_component_utils(pm_apb)
    virtual pm_apb_if vif;
    semaphore lock;
    function new(string name, uvm_component parent); super.new(name, parent); lock = new(1); endfunction
    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(virtual pm_apb_if)::get(this, "", "apb_vif", vif)) `uvm_fatal("CFG", "no apb_vif")
    endfunction
    task xfer(bit wr, bit [7:0] addr, bit [31:0] wdata, output bit [31:0] rdata);
        lock.get();
        @(posedge vif.clk);
        vif.psel <= 1; vif.penable <= 0; vif.pwrite <= wr; vif.paddr <= addr; vif.pwdata <= wdata;
        @(posedge vif.clk);
        vif.penable <= 1;
        @(posedge vif.clk);
        rdata = vif.prdata;
        if (vif.pslverr) `uvm_error("APB", $sformatf("PSLVERR at %02h", addr))
        vif.psel <= 0; vif.penable <= 0;
        lock.put();
    endtask
    task write(bit [7:0] addr, bit [31:0] data);
        bit [31:0] unused;
        xfer(1, addr, data, unused);
    endtask
    task read(bit [7:0] addr, output bit [31:0] data);
        xfer(0, addr, 0, data);
    endtask
endclass


// ---------------------------------------------------------------- stream source (clk_a)
class pm_a_driver extends uvm_component;
    `uvm_component_utils(pm_a_driver)
    virtual pm_a_if vif;
    pm_cfg cfg;
    uvm_analysis_port #(pm_word) ap;
    bit enabled = 0;
    int unsigned accepted;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(virtual pm_a_if)::get(this, "", "a_vif", vif)) `uvm_fatal("CFG", "no a_vif")
    endfunction
    task run_phase(uvm_phase phase);
        bit [31:0] next = $urandom;
        bit        offering = 0;
        vif.cb.valid <= 0;
        forever begin
            @(vif.cb);
            // a word that is offered stays offered, unchanged, until it is taken
            if (offering && vif.cb.ready === 1'b1) begin
                pm_word w = pm_word::type_id::create("w");
                w.data = next; w.t = $realtime;
                ap.write(w);
                accepted++;
                next = $urandom;
                offering = 0;
            end
            if (!offering && enabled && $urandom_range(99) < cfg.a_valid_pct) offering = 1;
            vif.cb.valid <= offering;
            vif.cb.data  <= next;
        end
    endtask
endclass


// ---------------------------------------------------------------- stream sink (clk_b)
class pm_b_monitor extends uvm_component;
    `uvm_component_utils(pm_b_monitor)
    virtual pm_b_if vif;
    pm_cfg cfg;
    uvm_analysis_port #(pm_word) ap;
    int unsigned received;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(virtual pm_b_if)::get(this, "", "b_vif", vif)) `uvm_fatal("CFG", "no b_vif")
    endfunction
    task run_phase(uvm_phase phase);
        bit rdy = 0;
        vif.cb.ready <= 0;
        forever begin
            @(vif.cb);
            if (rdy && vif.cb.valid === 1'b1) begin
                pm_word w = pm_word::type_id::create("w");
                w.data = vif.cb.data; w.t = $realtime;
                ap.write(w);
                received++;
            end
            rdy = ($urandom_range(99) < cfg.b_ready_pct);
            vif.cb.ready <= rdy;
        end
    endtask
endclass


// ---------------------------------------------------------------- scoreboard
`uvm_analysis_imp_decl(_in)
`uvm_analysis_imp_decl(_out)
class pm_scoreboard extends uvm_component;
    `uvm_component_utils(pm_scoreboard)
    uvm_analysis_imp_in  #(pm_word, pm_scoreboard) in_imp;
    uvm_analysis_imp_out #(pm_word, pm_scoreboard) out_imp;
    // reference model of the retained state
    bit [31:0] a_ctx = 32'h1234_5678;
    bit [15:0] a_seq = 0;
    bit [31:0] b_cnt = 0;
    bit [31:0] expected[$];
    int unsigned matched, mismatched, unexpected, flushed, a_resets, b_resets;
    function new(string name, uvm_component parent);
        super.new(name, parent);
        in_imp = new("in_imp", this); out_imp = new("out_imp", this);
    endfunction
    function void write_in(pm_word w);
        bit [31:0] y = (w.data ^ a_ctx) + (32'(a_seq) * 32'h9E37_79B1);
        a_ctx = {a_ctx[26:0], a_ctx[31:27]} ^ w.data ^ 32'(a_seq);
        a_seq++;
        expected.push_back(y);
    endfunction
    function void write_out(pm_word w);
        bit [31:0] want;
        if (expected.size() == 0) begin
            unexpected++;
            `uvm_error("SB", $sformatf("output %08h with nothing outstanding (duplicated or corrupt word)", w.data))
            return;
        end
        want = expected.pop_front() + b_cnt;
        b_cnt++;
        if (w.data !== want) begin
            mismatched++;
            if (mismatched <= 5)
                `uvm_error("SB", $sformatf("output #%0d: got %08h, expected %08h", matched + mismatched, w.data, want))
        end else matched++;
    endfunction
    // domain state lost (powered off without retention): back to reset values
    function void reset_a(); a_ctx = 32'h1234_5678; a_seq = 0; a_resets++; endfunction
    function void reset_b(); b_cnt = 0; b_resets++; endfunction
    // power-on reset: everything in flight is gone too
    function void flush();
        flushed += expected.size();
        expected.delete();
        reset_a(); reset_b();
    endfunction
    function void report_phase(uvm_phase phase);
        `uvm_info("SB", $sformatf("words checked %0d, mismatched %0d, unexpected %0d, lost to power-on reset %0d, A resets %0d, B resets %0d",
                                  matched, mismatched, unexpected, flushed, a_resets, b_resets), UVM_NONE)
    endfunction
endclass


// ---------------------------------------------------------------- coverage
class pm_coverage extends uvm_component;
    `uvm_component_utils(pm_coverage)
    int unsigned hits[string];
    string bin_names[$];
    string legal_pairs[] = '{"ON>A_GATED", "A_GATED>ON", "ON>A_RET", "A_RET>ON", "A_RET>ALL_RET",
                             "ALL_RET>A_RET", "ALL_RET>ON", "ON>OFF", "OFF>ON", "FAULT>OFF"};
    function new(string name, uvm_component parent);
        super.new(name, parent);
        foreach (legal_pairs[i]) bin_names.push_back({"transition ", legal_pairs[i]});
        bin_names.push_back("illegal request rejected");
        bin_names.push_back("every illegal request refused in every state");
        bin_names.push_back("request while busy rejected");
        bin_names.push_back("power-switch timeout -> FAULT");
        bin_names.push_back("power-on reset during a transition");
        bin_names.push_back("power-up while the switch is still ramping down");
        bin_names.push_back("clock gated with words in flight");
        bin_names.push_back("clk_a faster than clk_b");
        bin_names.push_back("clk_b faster than clk_a");
        bin_names.push_back("clk_aon slower than both");
        foreach (bin_names[i]) hits[bin_names[i]] = 0;
    endfunction
    function void hit(string b);
        if (!hits.exists(b)) `uvm_error("COV", {"unknown bin ", b})
        else hits[b]++;
    endfunction
    function void report_phase(uvm_phase phase);
        int n = 0;
        string s = "";
        foreach (bin_names[i]) begin
            if (hits[bin_names[i]] > 0) n++;
            s = {s, $sformatf("\n    %-40s %0d", bin_names[i], hits[bin_names[i]])};
        end
        `uvm_info("COV", $sformatf("functional coverage %0d/%0d bins%s", n, bin_names.size(), s), UVM_NONE)
    endfunction
endclass


// ---------------------------------------------------------------- environment
class pm_env extends uvm_env;
    `uvm_component_utils(pm_env)
    pm_cfg        cfg;
    pm_apb        apb;
    pm_a_driver   a_drv;
    pm_b_monitor  b_mon;
    pm_scoreboard sb;
    pm_coverage   cov;
    virtual pm_clk_if clk_vif;
    virtual pm_pwr_if pwr_vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
        if (!uvm_config_db#(pm_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("CFG", "no cfg")
        if (!uvm_config_db#(virtual pm_clk_if)::get(this, "", "clk_vif", clk_vif)) `uvm_fatal("CFG", "no clk_vif")
        if (!uvm_config_db#(virtual pm_pwr_if)::get(this, "", "pwr_vif", pwr_vif)) `uvm_fatal("CFG", "no pwr_vif")
        apb   = pm_apb::type_id::create("apb", this);
        a_drv = pm_a_driver::type_id::create("a_drv", this);
        b_mon = pm_b_monitor::type_id::create("b_mon", this);
        sb    = pm_scoreboard::type_id::create("sb", this);
        cov   = pm_coverage::type_id::create("cov", this);
        a_drv.cfg = cfg;
        b_mon.cfg = cfg;
    endfunction
    function void connect_phase(uvm_phase phase);
        a_drv.ap.connect(sb.in_imp);
        b_mon.ap.connect(sb.out_imp);
    endfunction
endclass
