// Environment of the Adapter testbench with a model of the Adapter as the
// design
module tb_d2d_adapter;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import adapter_register_types_pkg::*;
  import adapter_test_pkg::*;
  import adapter_selftest_pkg::*;

  // Short enough for many timeouts in one run
  localparam adapter_design_s DESIGN = '{
    timeout: 10000, linkerror: 100, pm_watch: 1000, pm_answer: 2000,
    config_credits: 4,
    has_data_clocks: 0, has_report_pins: 1, has_retimer_pins: 1,
    plays_registers: 0, first_block_base: 0
  };

  clock_reset_if clock_reset ();
  fdi_if fdi (
    .clock (clock_reset.clock),
    .reset (clock_reset.reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );
  rdi_if rdi (
    .clock (clock_reset.clock),
    .reset (clock_reset.reset),
    .transmit_clock (clock_reset.transmit_clock),
    .receive_clock (clock_reset.receive_clock)
  );
  adapter_register_if registers (
    .clock (clock_reset.clock),
    .reset (clock_reset.reset)
  );

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual fdi_if)::set(null, "uvm_test_top.*", "vif", fdi);
    uvm_config_db #(virtual rdi_if)::set(null, "uvm_test_top.*", "vif", rdi);
    uvm_config_db #(virtual adapter_register_if)::set(
        null, "uvm_test_top.*", "vif", registers);
    uvm_config_db #(virtual clock_reset_if)::set(
        null, "uvm_test_top", "clock_reset_vif", clock_reset);
    uvm_config_db #(adapter_design_s)::set(
        null, "uvm_test_top*", "design", DESIGN);
    adapter_env::type_id::set_type_override(adapter_selftest_env::get_type());
    run_test();
  end
endmodule
