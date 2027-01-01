// Design leaves a Domain Reset so late that it receives only the last
// microsecond of the remote's pattern. When it starts its own pattern, the
// remote has already timed out, and with equal times in RESET the next round
// starts in the same way. The link comes up once software gives the remote the
// longer time in RESET
class missed_start_test extends domain_reset_test;
  localparam int unsigned STARTS = 7;
  localparam int unsigned STEP_NS = 200;

  // Rounds with equal times, before software changes the time
  localparam int unsigned EQUAL_ROUNDS_MOST = 3;

  // Round that is already running when software changes the time
  localparam int unsigned LONGER_ROUNDS_MOST = 1;

  local int unsigned equal_rounds;

  `uvm_component_utils(missed_start_test)

  covergroup starts with function sample(int unsigned left_ns,
                                         int unsigned failures);
    option.per_instance = 1;
    option.comment = "SW-TRAIN-12, a start at the end of the remote's SBINIT";
    pattern_left: coverpoint left_ns {
      bins steps[STARTS] = {[0:STARTS * STEP_NS - 1]};
    }
    missed: coverpoint failures {
      bins never = {0};
      bins rounds[] = {[1:EQUAL_ROUNDS_MOST + LONGER_ROUNDS_MOST]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    starts = new();
  endfunction

  protected virtual function void react_to_failure();
    if (failures_seen >= equal_rounds) super.react_to_failure();
  endfunction

  virtual task run_stimulus();
    int unsigned steps[STARTS];
    foreach (steps[i]) steps[i] = i;
    steps.shuffle();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    foreach (steps[i]) begin
      int unsigned left_ns = steps[i] * STEP_NS + $urandom_range(STEP_NS - 1);
      equal_rounds = $urandom_range(EQUAL_ROUNDS_MOST, 1);
      start_late(left_ns);
      bring_up_link();
      `uvm_info("late_start_summary", $sformatf(
          "%0d ns of the pattern left, %0d trainings failed, %0d equal rounds",
          left_ns, failures_seen, equal_rounds), UVM_LOW)
      starts.sample(left_ns, failures_seen);
      if (failures_seen > equal_rounds + LONGER_ROUNDS_MOST)
        `uvm_error("link_up_after_longer_reset", $sformatf(
            "expected a link %0d rounds after the longer RESET, actual %0d",
            LONGER_ROUNDS_MOST, failures_seen - equal_rounds))
      exchange_data();
    end
  endtask

  // Design stays in reset, so that it receives no earlier pattern
  local task start_late(int unsigned left_ns);
    realtime reset_time = cfg.reset_minimum() *
                          logical_phy_config::CLOCK_PERIOD;
    end_link();
    sideband_cuts.cuts[SidebandDirectionToRemote] = 1;
    testbench_clock_vif.reset <= 1;
    wait (env.remote.status.state == StateSbInit);
    #(env.remote.local_residency_limit - reset_time - left_ns * 1ns);
    testbench_clock_vif.reset <= 0;
  endtask
endclass
