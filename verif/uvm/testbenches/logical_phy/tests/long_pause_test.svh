// Remote pauses between a header and its data for much longer than the
// duration of a message. The spec defines a minimum time there and no maximum,
// so the design waits, accepts the complete message and logs nothing. The rules
// of the log check that, and the rules of forwarded packets check that each
// write arrives
class long_pause_test extends retrain_test;
  localparam int unsigned LEAST_PAUSE = 32;
  localparam int unsigned PAUSE_SHORT = 700;
  localparam int unsigned PAUSE_LONG = 5000;
  localparam int unsigned EarlyRemoteReqWrite = 3;
  localparam int unsigned STATE_TIMEOUT = 200000;

  // Just below 2 ms, 2.5 ms, and longer than the 4 ms in which a remote could
  // have restarted
  localparam int unsigned PAUSE_BELOW_2_MS = 1500000;
  localparam int unsigned PAUSE_1_5_MS = 1200000;
  localparam int unsigned PAUSE_ABOVE_2_MS = 2000000;
  localparam int unsigned PAUSE_5_MS = 4000000;

  // Monitor detects a missing payload by time alone, which is never correct
  // in this test
  localparam realtime MONITOR_WAITS = 6ms;
  localparam time LONGEST_RUN = 60ms;

  // Design's own residency in RESET, 8 ms and more, isn't relevant for the
  // remote
  localparam int unsigned RESET_8_MS = 6400000;
  localparam int unsigned SEEDS_FOR_EACH = 4;

  `uvm_component_utils(long_pause_test)

  covergroup pauses with function sample(int unsigned clocks, bit is_training,
                                         bit is_pattern = 0);
    option.per_instance = 1;
    option.comment = "SB-PKT, a long pause between a header and its data";
    pause: coverpoint clocks {
      bins least = {LEAST_PAUSE};
      bins short_one = {PAUSE_SHORT};
      bins between = {[PAUSE_SHORT+1:PAUSE_LONG-1]};
      bins long_one = {PAUSE_LONG};
      bins ms[] = {PAUSE_1_5_MS, PAUSE_BELOW_2_MS, PAUSE_ABOVE_2_MS,
                    PAUSE_5_MS};
    }
    in_training: coverpoint is_training;
    data_is_pattern: coverpoint is_pattern;
    patterns: cross pause, data_is_pattern iff (!is_training) {
      ignore_bins taken_for_a_restart =
          binsof(pause.ms) intersect {PAUSE_ABOVE_2_MS, PAUSE_5_MS} &&
          binsof(data_is_pattern) intersect {1};
      ignore_bins not_driven =
          binsof(pause.ms) intersect {PAUSE_BELOW_2_MS} &&
          binsof(data_is_pattern) intersect {1} ||
          binsof(pause.ms) intersect {PAUSE_1_5_MS} &&
          binsof(data_is_pattern) intersect {0} ||
          binsof(pause.least) && binsof(data_is_pattern) intersect {0};
    }
    places: cross pause, in_training {
      ignore_bins the_usual_one = binsof(pause.least);
      ignore_bins over_time = binsof(pause.ms) &&
                              binsof(in_training) intersect {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pauses = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = STATE_TIMEOUT;
    cfg.post_randomize();
    cfg.sideband.header_silence_limit = MONITOR_WAITS;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  virtual task run_stimulus();
    int unsigned lengths[] = '{PAUSE_SHORT, PAUSE_LONG,
                               $urandom_range(PAUSE_LONG - 1, PAUSE_SHORT + 1)};
    int unsigned kind = $get_initial_random_seed() % SEEDS_FOR_EACH;
    super.run_stimulus();
    if (kind == 1) control_vif.reset_minimum = RESET_8_MS + $urandom_range(1000);

    // In Active first, because a failing training would hide the other cases
    foreach (lengths[i]) pause_in_active(lengths[i], EarlyRemoteReqWrite);
    foreach (lengths[i]) pause_in_active(lengths[i], 1, .writes_pattern(1));
    pause_in_active(LEAST_PAUSE, EarlyRemoteReqWrite, .writes_pattern(1));
    case (kind)
      1: pause_in_active(PAUSE_1_5_MS, 1, .writes_pattern(1));
      2: pause_in_active(PAUSE_BELOW_2_MS, 1);
      3: pause_in_active(PAUSE_ABOVE_2_MS, 1);
      0: pause_in_active(PAUSE_5_MS, 1);
    endcase
    control_vif.reset_minimum = cfg.reset_minimum();
    foreach (lengths[i]) begin
      cfg.remote.fixed_data_gap = lengths[i];

      // Design ends the link here, so no other failure is allowed
      env.training_ends.may_fail_trainings = 1;
      end_link();
      env.training_ends.may_fail_trainings = 0;
      bring_up_link();
      pauses.sample(lengths[i], 1);
      exchange_data();
    end
    cfg.remote.fixed_data_gap = 0;
  endtask

  // Data with the bits of the SBINIT pattern is still data. Only after a gap of
  // 2 ms or more does the design treat it as a restarted remote, which is a
  // documented limit of the design
  local task pause_in_active(int unsigned length, int unsigned writes,
                             bit writes_pattern = 0);
    cfg.remote.fixed_data_gap = length;
    repeat (writes) begin
      env.remote.messages.write_register(.writes_pattern(writes_pattern));
      #(length * logical_phy_config::CLOCK_PERIOD);
      #(forwarding_checker::LONGEST_TRANSFER);
    end
    pauses.sample(length, 0, writes_pattern);
  endtask
endclass
