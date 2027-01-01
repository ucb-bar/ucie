// Both sides of one FDI, each driven by an agent
module tb_fdi;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import fdi_selftest_pkg::*;

  clock_reset_if clock_reset ();
  fdi_if fdi (
    .clock (clock_reset.clock),
    .reset (clock_reset.reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual fdi_if)::set(
        null, "uvm_test_top.*", "vif", fdi);
    uvm_config_db #(virtual clock_reset_if)::set(
        null, "uvm_test_top", "clock_reset_vif", clock_reset);
    run_test();
  end
endmodule
