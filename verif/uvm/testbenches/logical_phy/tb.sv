// Testbench of the logical PHY. The Adapter, the PHY and the remote die are
// models
module tb;
  timeunit 1ns;
  timeprecision 100fs;

  import uvm_pkg::*;
  import logical_phy_test_pkg::*;

  testbench_clock_if clocks ();

  logic transmit_clock_out;
  logic receive_clock_out;
  logic sideband_clock;
  logic sideband_first;
  logic sideband_second;
  logic sideband_strobe_enable;
  logic [3:0] rate_requested;
  logic rate_request;
  logic local_clock_request;

  control_if control (
    .clock (clocks.clock),
    .reset (clocks.reset)
  );
  rdi_if rdi (
    .clock (clocks.clock),
    .reset (clocks.reset),
    .transmit_clock (transmit_clock_out),
    .receive_clock (receive_clock_out)
  );
  phy_port_if phy_pins (
    .clock (clocks.clock),
    .reset (clocks.reset),
    .rate (rate_requested),
    .rate_req (rate_request),
    .rate_ack (phy_pins.ack),
    .lock (1'b1),
    .switch_req (local_clock_request),
    .switch_ack (phy_pins.switched),
    .local_rate (rate_requested),
    .local_lock (1'b1),
    .local_switch_ack (local_clock_request),
    .local_clk_chosen (local_clock_request),
    .local_clk_on (1'b1)
  );
  word_port_if words (
    .rate (phy_pins.keep_previous_lock ? phy_pins.stale_rate : rate_requested),
    .uses_local_clock (phy_pins.switched),
    .requests_local_clock (local_clock_request)
  );

  // Remote's output, and the part of it that reaches the wires
  sideband_serial_if inside_remote (.unit_clock (clocks.remote_clock));
  sideband_serial_if from_remote (.unit_clock (clocks.remote_clock));
  sideband_power_if remote_power (
    .strobe_in (inside_remote.strobe),
    .data_in (inside_remote.data)
  );
  sideband_serial_if to_remote (.unit_clock (sideband_clock));
  sideband_start_if starts (.strobe_enable (sideband_strobe_enable));

  logical_phy_pins pins (.*);

  // Output cell captures both halves of a cycle at its rising edge, and
  // sends one during the high phase of the clock and one during the low phase
  logic second_half = 0;

  // Before the first clock edge in reset the flops of the design are undefined
  logic has_started = 0;
  logic sideband_strobe = 0;
  logic sideband_data = 0;

  always @(posedge sideband_clock) begin
    sideband_strobe = sideband_strobe_enable && has_started;
    sideband_data = sideband_first && has_started;
    second_half = sideband_second && has_started;

    // Clock that starts at a random level may rise at time 0 as well
    if ($realtime > 0) has_started = 1;
  end

  always @(negedge sideband_clock) begin
    sideband_strobe = 0;
    sideband_data = second_half;
  end

  assign from_remote.strobe = remote_power.strobe;
  assign from_remote.data = remote_power.data;
  assign to_remote.strobe = sideband_strobe;
  assign to_remote.data = sideband_data;

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual testbench_clock_if)::set(
        null, "uvm_test_top", "clocks", clocks);
    uvm_config_db #(virtual control_if)::set(
        null, "uvm_test_top*", "control", control);
    uvm_config_db #(virtual rdi_if)::set(null, "*.adapter*", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.forwarded_*", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.drain", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.presence", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.routes", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.valid_errors", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.framing_errors", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(
        null, "*.training_retries", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(
        null, "*.training_triggers", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(
        null, "*.active_requests", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(
        null, "*.failure_reasons", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.adapter_edges", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(
        null, "*.retrain_requests", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.link_reports", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "*.receive_drops", "vif", rdi);
    uvm_config_db #(virtual rdi_if)::set(null, "uvm_test_top", "vif", rdi);
    uvm_config_db #(virtual word_port_if)::set(null, "*.phy*", "vif", words);
    uvm_config_db #(virtual word_port_if)::set(
        null, "*.clock_ends", "words", words);
    uvm_config_db #(virtual word_port_if)::set(
        null, "uvm_test_top", "words", words);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "uvm_test_top", "from_remote", inside_remote);
    uvm_config_db #(virtual word_port_if)::set(
        null, "*.receivers_ready", "vif", words);
    uvm_config_db #(virtual word_port_if)::set(
        null, "*.control_pins", "vif", words);
    uvm_config_db #(virtual word_port_if)::set(
        null, "*.end_requests", "vif", words);
    uvm_config_db #(virtual word_port_if)::set(
        null, "*.valid_window", "vif", words);
    uvm_config_db #(virtual phy_port_if)::set(
        null, "uvm_test_top", "phy_pins", phy_pins);
    uvm_config_db #(virtual phy_port_if)::set(
        null, "*.end_requests", "phy_pins", phy_pins);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.sideband.monitor*", "from_remote_vif", from_remote);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.corrupted_messages", "from_remote_vif", from_remote);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.sideband.driver", "from_remote_vif", inside_remote);
    uvm_config_db #(virtual sideband_start_if)::set(
        null, "*", "starts", starts);
    uvm_config_db #(virtual sideband_power_if)::set(
        null, "*.remote.power", "vif", remote_power);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.sideband*", "to_remote_vif", to_remote);
    uvm_config_db #(virtual sideband_serial_if)::set(
        null, "*.cut_messages", "to_remote_vif", to_remote);
    run_test();
  end
endmodule
