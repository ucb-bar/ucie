// Two sideband agents connected to each other, by serial wires and by packet
// buses
module tb_sideband;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import sideband_selftest_pkg::*;

  // Half a bit time of the 800 MT/s link
  localparam realtime HALF_UNIT_INTERVAL = 0.625ns;
  localparam int unsigned RESET_CLOCKS = 5;

  logic clk_unit_interval = 0;
  logic reset = 1;

  always #HALF_UNIT_INTERVAL clk_unit_interval = !clk_unit_interval;

  initial begin
    repeat (RESET_CLOCKS) @(posedge clk_unit_interval);
    reset <= 0;
  end

  sideband_serial_if serial_to_right (.unit_clock(clk_unit_interval));
  sideband_serial_if serial_to_left (.unit_clock(clk_unit_interval));
  sideband_parallel_if parallel_to_right (
    .clock (clk_unit_interval),
    .reset (reset)
  );
  sideband_parallel_if parallel_to_left (
    .clock (clk_unit_interval),
    .reset (reset)
  );

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.m_left_agent*", "from_remote_vif", serial_to_right);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.m_left_agent*", "to_remote_vif", serial_to_left);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.m_right_agent*", "from_remote_vif", serial_to_left);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.m_right_agent*", "to_remote_vif", serial_to_right);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_left_agent*", "from_remote_vif", parallel_to_right);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_left_agent*", "to_remote_vif", parallel_to_left);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_right_agent*", "from_remote_vif", parallel_to_left);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_right_agent*", "to_remote_vif", parallel_to_right);

    // Passive agent samples the same signals as the left die
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.m_watcher_agent*", "from_remote_vif", serial_to_right);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.m_watcher_agent*", "to_remote_vif", serial_to_left);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_watcher_agent*", "from_remote_vif", parallel_to_right);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_watcher_agent*", "to_remote_vif", parallel_to_left);
    run_test();
  end
endmodule
