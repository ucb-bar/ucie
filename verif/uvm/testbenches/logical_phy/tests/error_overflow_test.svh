// Remote's tests are so long that a failed Lane has more errors than 16
// bits can count. A counter that wraps would hold a few hundred errors, which
// the threshold allows, and the Lane would appear good
class error_overflow_test extends degrade_test;
  // About half of the UI of a dead Lane are wrong, so 66560 of these. Noise
  // spreads that number by 182, and any dead Lane has to exceed 16 bits
  localparam int unsigned BURST_UI = 4160;
  localparam int unsigned IDLE_UI = 32;
  localparam int unsigned BURSTS = 32;

  // Above the remainder of 66560 in 16 bits, and far below the complete count.
  // The next values are the highest ones that 16 bits can hold, which a failed
  // Lane still exceeds
  localparam bit [15:0] THRESHOLDS[] = '{2400, 65530, 65534, 65535};
  localparam int unsigned LONG_TIMEOUT = 200000;

  local wrong_ui_count wrong_ui;

  `uvm_component_utils(error_overflow_test)

  // Rate at which the Lanes start to fail isn't reached in each run, so the
  // test has to run until each threshold was combined with such a count
  covergroup overflows with function sample(bit [15:0] threshold);
    option.per_instance = 1;
    option.comment = "TEST-07, more wrong UI on a Lane than 16 bits hold";
    allowed: coverpoint threshold {bins each[] = {2400, 65530, 65534, 65535};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    overflows = new();
  endfunction

  protected virtual function void adjust_config();
    pattern_settings long_one = pattern_settings::type_id::create("long_one");
    super.adjust_config();
    long_one.kind = PatternKindLfsr;
    long_one.is_burst_mode = 1;
    long_one.burst_ui = BURST_UI;
    long_one.idle_ui = IDLE_UI;
    long_one.iterations = BURSTS;
    cfg.remote.debug_settings = long_one;
    cfg.remote.error_threshold =
        THRESHOLDS[$get_initial_random_seed() % THRESHOLDS.size()];
    cfg.remote.aggregate_percent = PERCENT / 2;
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.post_randomize();
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    wrong_ui = wrong_ui_count::type_id::create("wrong_ui");
    wrong_ui.threshold = 32'(cfg.remote.error_threshold);
    wrong_ui_count::newest = wrong_ui;
    env.from_remote.wrong_ui = wrong_ui;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    if (wrong_ui.overflows > 0) overflows.sample(cfg.remote.error_threshold);
    `uvm_info("late_start_beyond_16_bits", $sformatf(
        "threshold %0d, %0d patterns with more wrong UI than 65535 on a Lane",
        cfg.remote.error_threshold, wrong_ui.overflows), UVM_LOW)
  endfunction
endclass
