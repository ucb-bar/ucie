// Reset of the design during the last bit of a message, mostly with a single
// clock edge inside. The output cell already holds that bit, so the message
// completes. The next message may only follow after a training
class short_reset_test extends domain_reset_test;
  localparam int unsigned ROUNDS = 6;
  localparam int unsigned MESSAGE_BITS = 64;
  localparam realtime BIT = 1.25ns;

  // Within the high half of the last bit
  localparam realtime INTO_BIT = 0.05ns;

  // Chip deasserts the reset after an edge of this clock, so every reset
  // contains at least one edge
  localparam realtime BEHIND_EDGE = 0.05ns;
  localparam int unsigned EDGES_MOST = 3;
  localparam int unsigned ONE_EDGE_PERCENT = 75;

  local virtual sideband_start_if sideband_start_vif;

  `uvm_component_utils(short_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_start_if)::get(this, "", "starts",
                                                         sideband_start_vif))
      `uvm_fatal("missing_interface", "no sideband_start_if named starts")
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    repeat (ROUNDS) begin
      pulse_in_last_bit();
      reset_dies(1);
      start_training();
      bring_up_link();
      exchange_data();
    end
  endtask

  // First message of a Retrain has no data. The cell captures a bit one
  // cycle after the enable
  local task pulse_in_last_bit();
    int unsigned edges = $urandom_range(PERCENT - 1) < ONE_EDGE_PERCENT ?
                         1 : $urandom_range(EDGES_MOST, 2);
    fork
      request_local_retrain();
    join_none
    @(sideband_start_vif.first_bit);
    #(MESSAGE_BITS * BIT + INTO_BIT);
    testbench_clock_vif.reset = 1;
    repeat (edges) @(posedge testbench_clock_vif.clock);
    #(BEHIND_EDGE);
    testbench_clock_vif.reset = 0;
    #(MESSAGE_BITS * BIT);
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.reset_times.ended_in_reset < ROUNDS)
      `uvm_error("short_resets", $sformatf(
          "expected %0d messages with a reset in their last bit, actual %0d",
          ROUNDS, env.reset_times.ended_in_reset))
  endfunction
endclass
