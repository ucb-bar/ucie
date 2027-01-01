// Software of both dies changes the settings and thresholds of the
// data-to-clock tests with each training. The counts use all bits of their
// fields, and the number of errors is exactly at the active threshold or one
// above it
class test_settings_test extends every_rate_test;
  localparam int unsigned TRAININGS = 5;
  localparam int unsigned TESTS_MOST = 2;
  localparam int unsigned STEPS_MOST = 2;

  // Maximum number of bursts takes 0.3 ms at 4 GT/s, and a state contains a
  // few such tests
  localparam int unsigned LONG_TIMEOUT = 1200000;
  localparam time LONGEST_RUN = 60ms;
  localparam int unsigned WIDE_FIELDS = 4;

  // Register for each Lane has 12 bits, and the field of a message 16
  localparam int unsigned OWN_THRESHOLD_MOST = 4095;
  localparam int unsigned THRESHOLD_MOST = 65535;

  // Percentage of trainings in which the settings of software replace the
  // pattern of the state. In the others the registers may hold any value
  localparam int unsigned OVERRIDE_PERCENT = 70;

  `uvm_component_utils(test_settings_test)

  covergroup settings with function sample(bit is_local_test, bit is_in_use,
                                           pattern_settings settings);
    option.per_instance = 1;
    option.comment = "D2C start requests, the settings of software";
    side: coverpoint is_local_test;
    used: coverpoint is_in_use;
    threshold: coverpoint settings.error_threshold {
      bins none = {0};
      bins few = {[1:3]};
      bins some = {[4:64]};
      bins many = {[65:4095]};
      bins most = {[4096:$]};
    }
    burst: coverpoint settings.burst_ui {
      bins short_ones = {[1:4095]};
      bins usual = {4096};
      bins long_ones = {[4097:32767]};
      bins longest = {[32768:$]};
    }
    idle: coverpoint settings.idle_ui {
      bins none = {0};
      bins short_ones = {[1:4095]};
      bins long_ones = {[4096:32767]};
      bins longest = {[32768:$]};
    }
    iterations: coverpoint settings.iterations {
      bins once = {1};
      bins few = {[2:4095]};
      bins many = {[4096:32767]};
      bins most = {[32768:$]};
    }
    side_and_threshold: cross side, threshold {
      ignore_bins no_such_bits = binsof(side) intersect {1} &&
                                 binsof(threshold.most);
    }
    side_and_burst: cross side, used, burst;
    side_and_idle: cross side, used, idle;
    side_and_iterations: cross side, used, iterations;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    settings = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.remote.fewest_tests = 1;
    cfg.remote.most_tests = TESTS_MOST;
    cfg.remote.sweep_percent = PERCENT / 2;
    cfg.remote.most_sweep_steps = STEPS_MOST;
    cfg.remote.aggregate_percent = PERCENT / 2;
    cfg.remote.low_result_percent = PERCENT / 2;
    cfg.remote.debug_settings =
        pattern_settings::type_id::create("debug_settings");
    cfg.post_randomize();
    draw_settings(0);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  virtual task run_stimulus();
    predict_link();
    testbench_clock_vif.apply_reset();
    draw_tuner();
    start_training();
    bring_up_link();
    exchange_data();
    for (int unsigned training = 1; training < TRAININGS; training++) begin
      bit is_retrain = $urandom_range(1);
      if (!is_retrain) begin
        env.training_ends.may_fail_trainings = 1;
        end_link();
        env.training_ends.may_fail_trainings = 0;
      end
      draw_settings(training);
      set_test_pins();
      draw_tuner();
      if (is_retrain) begin
        env.remote.request_retrain();
        wait (env.remote.status.state == StatePhyRetrain);
      end
      bring_up_link();
      exchange_data();
    end
    check_link();
  endtask

  local function void draw_tuner();
    env.tuner.runs_tests = 1;
    env.tuner.sweeps = $urandom_range(1);
  endfunction

  // Each run covers the maximum value of each field on either side, but never
  // of the same field on both sides at once
  local function void draw_settings(int unsigned training);
    int unsigned turn = $get_initial_random_seed() + training;
    pattern_settings::maximized_count_e local_field =
        pattern_settings::maximized_count_e'(turn % WIDE_FIELDS);
    pattern_settings::maximized_count_e field =
        pattern_settings::maximized_count_e'((turn + 2) % WIDE_FIELDS);
    pattern_settings of_the_remote = cfg.remote.debug_settings;
    cfg.overrides_tests = happens(OVERRIDE_PERCENT);
    cfg.test_setup.draw_wide(local_field);
    cfg.lane_error_threshold = 16'(draw_threshold_up_to(OWN_THRESHOLD_MOST));
    cfg.test_setup.error_threshold = cfg.lane_error_threshold;
    cfg.test_setup.is_aggregate = 0;
    cfg.test_setup.clock_phase = 0;
    of_the_remote.draw_wide(field);
    of_the_remote.clock_phase = 0;
    cfg.remote.error_threshold = 16'(draw_threshold_up_to(THRESHOLD_MOST));
    of_the_remote.error_threshold = cfg.remote.error_threshold;
    settings.sample(1, cfg.overrides_tests, cfg.test_setup);
    settings.sample(0, 1, of_the_remote);
    `uvm_info("pattern_settings_used", $sformatf("the design%s %s, the remote's %s",
        cfg.overrides_tests ? "" : " not in use",
        cfg.test_setup.convert2string(), of_the_remote.convert2string()),
        UVM_LOW)
  endfunction

  local function int unsigned draw_threshold_up_to(int unsigned most);
    randcase
      1: return 0;
      3: return $urandom_range(3, 1);
      2: return $urandom_range(64, 4);
      3: return $urandom_range(most, 65);
    endcase
  endfunction

  local function void set_test_pins();
    control_vif.overrides_tests = cfg.overrides_tests;
    control_vif.setup_sends_lane_id = cfg.test_setup.kind == PatternKindLaneId;
    control_vif.setup_is_burst_mode = cfg.test_setup.is_burst_mode;
    control_vif.setup_burst_ui = cfg.test_setup.burst_ui;
    control_vif.setup_idle_ui = cfg.test_setup.idle_ui;
    control_vif.setup_iterations = cfg.test_setup.iterations;
    control_vif.setup_error_threshold = cfg.test_setup.error_threshold;
    control_vif.lane_error_threshold = cfg.lane_error_threshold;
  endfunction
endclass
