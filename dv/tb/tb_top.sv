// Testbench top: subsystem, interfaces, power-switch model, bound assertions.
`include "uvm_macros.svh"

package pm_tb_pkg;
    import uvm_pkg::*;
    `include "pm_env.svh"
    `include "pm_tests.svh"
endpackage


module tb_top;
    import uvm_pkg::*;
    import pm_tb_pkg::*;

    pm_clk_if clk_if ();
    pm_pwr_if pwr_if ();
    pm_apb_if apb_if (clk_if.clk_aon);
    pm_a_if   a_if (clk_if.clk_a);
    pm_b_if   b_if (clk_if.clk_b);

    pm_subsystem dut (
        .por_n(clk_if.por_n), .clk_aon(clk_if.clk_aon), .clk_a(clk_if.clk_a), .clk_b(clk_if.clk_b),
        .psel(apb_if.psel), .penable(apb_if.penable), .pwrite(apb_if.pwrite), .paddr(apb_if.paddr),
        .pwdata(apb_if.pwdata), .prdata(apb_if.prdata), .pready(apb_if.pready), .pslverr(apb_if.pslverr),
        .irq(apb_if.irq),
        .pwr_en_a(pwr_if.pwr_en_a), .pwr_ok_a(pwr_if.pwr_ok_a), .pwr_en_b(pwr_if.pwr_en_b), .pwr_ok_b(pwr_if.pwr_ok_b),
        .a_in_valid(a_if.valid), .a_in_data(a_if.data), .a_in_ready(a_if.ready),
        .b_out_valid(b_if.valid), .b_out_data(b_if.data), .b_out_ready(b_if.ready)
    );

    bind pm_subsystem pm_sva u_sva (
        .por_n, .clk_aon, .rst_aon_n, .clk_root, .rst_root_n, .gclk, .pwr_ok, .pwr_en, .iso, .clk_en, .rst_req, .stop,
        .save_req, .restore_req, .save_done, .restore_done, .pwr_ok_s, .clk_en_ack, .rst_n_ack, .idle_s,
        .dom_rst_n, .pm_state, .pm_target, .pm_busy, .fifo_wr, .fifo_full, .fifo_rd, .fifo_empty,
        .a_in_ready, .b_out_valid, .clk_on, .stop_s
    );
    bind pm_async_fifo pm_fifo_sva #(.AW(AW)) u_fifo_sva (.wclk, .wrst_n, .wgray, .rclk, .rrst_n, .rgray);

    initial begin
        uvm_config_db#(virtual pm_clk_if)::set(null, "*", "clk_vif", clk_if);
        uvm_config_db#(virtual pm_pwr_if)::set(null, "*", "pwr_vif", pwr_if);
        uvm_config_db#(virtual pm_apb_if)::set(null, "*", "apb_vif", apb_if);
        uvm_config_db#(virtual pm_a_if)::set(null, "*", "a_vif", a_if);
        uvm_config_db#(virtual pm_b_if)::set(null, "*", "b_vif", b_if);
        run_test();
    end
endmodule
