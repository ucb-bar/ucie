// Testbench with two dies and one channel in each direction
`timescale 1ps/100fs
module tb;
  import uvm_pkg::*;
  import ucie_test_pkg::*;

  clock_if a_clocks ();
  clock_if b_clocks ();
  progress_if progress ();

  irq_if a_irqs ();
  irq_if b_irqs ();

  link_if a_link ();
  link_if b_link ();

  ucie_channel a_to_b (.link(a_link));
  ucie_channel b_to_a (.link(b_link));

  tl_if a_reg (.clock(a_clocks.clk_chip), .reset(a_clocks.chip_reset));
  tl_if a_req (.clock(a_clocks.clk_chip), .reset(a_clocks.chip_reset));
  tl_if a_mem (.clock(a_clocks.clk_chip), .reset(a_clocks.chip_reset));
  tl_if b_reg (.clock(b_clocks.clk_chip), .reset(b_clocks.chip_reset));
  tl_if b_req (.clock(b_clocks.clk_chip), .reset(b_clocks.chip_reset));
  tl_if b_mem (.clock(b_clocks.clk_chip), .reset(b_clocks.chip_reset));

  die_wrapper dut_a (
    .clocks (a_clocks),
    .regs   (a_reg),
    .req    (a_req),
    .mem    (a_mem),
    .out    (a_link),
    .in     (b_link),
    .irqs   (a_irqs)
  );

  die_wrapper dut_b (
    .clocks (b_clocks),
    .regs   (b_reg),
    .req    (b_req),
    .mem    (b_mem),
    .out    (b_link),
    .in     (a_link),
    .irqs   (b_irqs)
  );

  initial begin
    uvm_config_db#(virtual clock_if)::set(null, "*", "die_a_clocks", a_clocks);
    uvm_config_db#(virtual clock_if)::set(null, "*", "die_b_clocks", b_clocks);
    uvm_config_db#(virtual irq_if)::set(null, "*", "die_a_irqs", a_irqs);
    uvm_config_db#(virtual irq_if)::set(null, "*", "die_b_irqs", b_irqs);
    uvm_config_db#(virtual progress_if)::set(null, "*", "progress", progress);
    uvm_config_db#(virtual tl_if)::set(null, "*", "die_a_reg", a_reg);
    uvm_config_db#(virtual tl_if)::set(null, "*", "die_a_req", a_req);
    uvm_config_db#(virtual tl_if)::set(null, "*", "die_a_mem", a_mem);
    uvm_config_db#(virtual tl_if)::set(null, "*", "die_b_reg", b_reg);
    uvm_config_db#(virtual tl_if)::set(null, "*", "die_b_req", b_req);
    uvm_config_db#(virtual tl_if)::set(null, "*", "die_b_mem", b_mem);
    uvm_config_db#(virtual link_if)::set(null, "*", "die_a_link", a_link);
    uvm_config_db#(virtual link_if)::set(null, "*", "die_b_link", b_link);
    uvm_config_db#(virtual rx_queue_if)::set(null, "*", "die_a_rx_queue",
                                             dut_a.u_die.ucie.u_rx_queue);
    uvm_config_db#(virtual rx_queue_if)::set(null, "*", "die_b_rx_queue",
                                             dut_b.u_die.ucie.u_rx_queue);
    uvm_config_db#(virtual phy_words_if)::set(null, "*", "die_a_phy_words",
                                              dut_a.u_die.ucie.u_phy_words);
    uvm_config_db#(virtual phy_words_if)::set(null, "*", "die_b_phy_words",
                                              dut_b.u_die.ucie.u_phy_words);
    uvm_config_db#(virtual first_ui_if)::set(null, "*", "die_a_first_ui",
                                             dut_a.u_die.ucie.u_first_ui);
    uvm_config_db#(virtual first_ui_if)::set(null, "*", "die_b_first_ui",
                                             dut_b.u_die.ucie.u_first_ui);
    uvm_config_db#(virtual phy_log_if)::set(null, "*", "die_a_phy_log",
      dut_a.u_die.ucie.controller.ucieDigital_logicalPhy.u_log);
    uvm_config_db#(virtual phy_log_if)::set(null, "*", "die_b_phy_log",
      dut_b.u_die.ucie.controller.ucieDigital_logicalPhy.u_log);
    uvm_config_db#(virtual reg_port_if)::set(null, "*", "die_a_reg_port",
      dut_a.u_die.ucie.controller.u_reg_port);
    uvm_config_db#(virtual reg_port_if)::set(null, "*", "die_b_reg_port",
      dut_b.u_die.ucie.controller.u_reg_port);
    uvm_config_db#(virtual phy_port_if)::set(null, "*", "die_a_phy_port",
                                             dut_a.u_die.ucie.u_phy_port.pins);
    uvm_config_db#(virtual phy_port_if)::set(null, "*", "die_b_phy_port",
                                             dut_b.u_die.ucie.u_phy_port.pins);
    uvm_config_db#(virtual fdi_if)::set(null, "*die_a_fdi", "vif",
      dut_a.u_die.ucie.controller.ucieDigital_d2dAdapter.u_fdi.pins);
    uvm_config_db#(virtual fdi_if)::set(null, "*die_b_fdi", "vif",
      dut_b.u_die.ucie.controller.ucieDigital_d2dAdapter.u_fdi.pins);
    uvm_config_db#(virtual word_if)::set(null, "*die_a_words", "vif",
                                         dut_a.u_die.ucie.u_words.pins);
    uvm_config_db#(virtual word_if)::set(null, "*die_b_words", "vif",
                                         dut_b.u_die.ucie.u_words.pins);
    run_test();
  end
endmodule
