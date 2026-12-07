// Clock generator, power-switch model and per-domain interfaces.

// Three free-running clocks with per-test periods and a little jitter, plus
// the power-on reset. Periods are randomised per seed by the test, so each run
// sees a different phase relationship.
interface pm_clk_if;
    logic    clk_aon = 1'b0;
    logic    clk_a   = 1'b0;
    logic    clk_b   = 1'b0;
    logic    por_n   = 1'b0;
    realtime period_aon = 20.0;
    realtime period_a   = 5.0;
    realtime period_b   = 8.0;
    int      jitter_pct = 2;

    function automatic realtime half(realtime p);
        realtime h = p / 2.0;
        if (jitter_pct != 0)
            h = h * (1.0 + (real'($urandom_range(2 * jitter_pct * 10)) / 10.0 - jitter_pct) / 100.0);
        return h;
    endfunction

    initial begin #0.71; forever #(half(period_aon)) clk_aon = ~clk_aon; end
    initial begin #0.23; forever #(half(period_a))   clk_a   = ~clk_a;   end
    initial begin #1.37; forever #(half(period_b))   clk_b   = ~clk_b;   end
endinterface


// Platform power switches. Each acknowledges its enable after a random ramp
// time. A transition, once started, completes: a switch that has begun turning
// off reaches off (and reports it) before it can turn on again, as a real
// header/footer switch chain does. A switch can be told to ignore the next
// request (stuck), which is how the tests inject a power-switch fault.
interface pm_pwr_if;
    logic pwr_en_a, pwr_en_b;
    logic pwr_ok_a = 1'b0;
    logic pwr_ok_b = 1'b0;
    realtime ramp_min = 30.0, ramp_max = 400.0;        // ns
    bit stuck_a = 0, stuck_b = 0;
    int unsigned ramps = 0;

    function automatic realtime ramp();
        return ramp_min + (ramp_max - ramp_min) * real'($urandom_range(1000)) / 1000.0;
    endfunction

    // follow the enable after a ramp; a stuck switch ignores it until it is released
    initial forever begin
        logic target;
        wait (!stuck_a && pwr_ok_a !== pwr_en_a && pwr_en_a !== 1'bx);
        target = pwr_en_a;
        #(ramp());
        if (!stuck_a) begin pwr_ok_a = target; ramps++; end
        if ($test$plusargs("pwr_trace")) $display("%t pwr A: en=%b ok=%b", $realtime, pwr_en_a, pwr_ok_a);
    end
    initial forever begin
        logic target;
        wait (!stuck_b && pwr_ok_b !== pwr_en_b && pwr_en_b !== 1'bx);
        target = pwr_en_b;
        #(ramp());
        if (!stuck_b) begin pwr_ok_b = target; ramps++; end
        if ($test$plusargs("pwr_trace")) $display("%t pwr B: en=%b ok=%b", $realtime, pwr_en_b, pwr_ok_b);
    end
endinterface


interface pm_apb_if (input logic clk);
    logic        psel = 0, penable = 0, pwrite = 0;
    logic [7:0]  paddr = 0;
    logic [31:0] pwdata = 0;
    logic [31:0] prdata;
    logic        pready, pslverr, irq;
endinterface


// Domain A stream input
interface pm_a_if (input logic clk);
    logic        valid = 0;
    logic [31:0] data = 0;
    logic        ready;
    clocking cb @(posedge clk);
        default input #1step output #0.1;
        output valid, data;
        input  ready;
    endclocking
endinterface


// Domain B stream output
interface pm_b_if (input logic clk);
    logic        valid;
    logic [31:0] data;
    logic        ready = 0;
    clocking cb @(posedge clk);
        default input #1step output #0.1;
        input  valid, data;
        output ready;
    endclocking
endinterface
