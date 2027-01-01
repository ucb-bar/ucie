// Software of either die requests Burst mode with a single burst that ends
// within a word, and with too little idle time after it to fill that word. The
// complete burst has to be compared, as in Continuous mode, and the data errors
// are in its last bits
class lone_burst_test extends every_rate_test;
  localparam int unsigned ENDS_IN_WORD = 3;
  localparam int unsigned WORDS_MOST = 4;
  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam int unsigned ONLY_WE = 0;
  localparam int unsigned ONLY_THE_REMOTE = 1;
  localparam int unsigned SIDES = 3;

  // Largest threshold for which one more error still fits into the partial
  // word at the end
  localparam int unsigned THRESHOLD_MOST = 3;
  localparam int unsigned TESTS = 4;
  localparam int unsigned SEEDS_WITH_A_CLEAN_ONE = 8;

  local start_request_watch requests;
  local bit stays_clean;

  // Applied after MBINIT
  local bit overrides_local_settings;
  local pattern_settings of_the_remote;

  `uvm_component_utils(lone_burst_test)

  covergroup lone_bursts with function sample(
      int unsigned rest_ui, bit has_idle, bit is_long, bit is_from_remote);
    option.per_instance = 1;
    option.comment = "A single burst in Burst mode that doesn't fill its word";
    rest: coverpoint rest_ui {bins lengths[] = {8, 16, 24};}
    idle: coverpoint has_idle;
    long: coverpoint is_long;
    sender: coverpoint is_from_remote;
    all: cross rest, idle, sender;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    lone_bursts = new();
  endfunction

  // Seed selects the end position in the word, the side whose software
  // requests the burst and whether there is any idle time, and 18 consecutive
  // seeds cover all combinations. One seed in eight has no errors
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    int unsigned rest_ui = (seed % ENDS_IN_WORD + 1) * GROUP_UI;
    int unsigned requester_side = seed / ENDS_IN_WORD % SIDES;
    bit has_idle = seed / (ENDS_IN_WORD * SIDES) % 2;
    super.adjust_config();
    if (requester_side != ONLY_THE_REMOTE) begin
      overrides_local_settings = 1;
      set_burst(cfg.test_setup, rest_ui, has_idle);
      cfg.test_setup.clock_phase = 0;
    end
    stays_clean = $urandom_range(SEEDS_WITH_A_CLEAN_ONE - 1) == 0;
    cfg.spoiled_tests_percent = stays_clean ? 0 : PERCENT;
    cfg.remote.aggregate_percent = 0;
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.remote.error_threshold = 16'($urandom_range(THRESHOLD_MOST));
    cfg.lane_error_threshold = 16'($urandom_range(THRESHOLD_MOST));
    cfg.test_setup.is_aggregate = 0;
    cfg.test_setup.error_threshold = cfg.lane_error_threshold;
    cfg.post_randomize();
    if (requester_side == ONLY_WE) return;
    of_the_remote = pattern_settings::type_id::create("of_the_remote");
    set_burst(of_the_remote, rest_ui, has_idle);
  endfunction

  local function void set_burst(pattern_settings settings,
                                int unsigned rest_ui, bit has_idle);
    int unsigned words = $urandom_range(WORDS_MOST, 1);
    settings.kind = PatternKindLfsr;
    settings.is_burst_mode = 1;
    settings.burst_ui = 16'(words * WORD_UI + rest_ui);
    settings.idle_ui =
        has_idle ? 16'($urandom_range(WORD_UI - rest_ui - 1, 1)) : 0;
    settings.iterations = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    requests = start_request_watch::type_id::create("requests", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    requests.status = env.remote.status;
    env.sideband.packet_port.connect(requests.analysis_export);
  endfunction

  // MBINIT requires 16 consecutive good Lane IDs, which don't fit into this
  // pattern
  virtual task run_stimulus();
    env.from_remote.faults.counted.are_last = 1;
    env.tuner.runs_tests = overrides_local_settings;
    fork
      begin
        // State may have any value before the first reset
        wait (env.remote.status.state == StateMbInitParam);
        wait (control_vif.link_state === MBTRAIN_CODE);
        cfg.overrides_tests = overrides_local_settings;
        control_vif.overrides_tests = overrides_local_settings;
        cfg.remote.debug_settings = of_the_remote;
        cfg.remote.sends_valid_in_bursts = of_the_remote != null;
      end
    join_none
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    bit has_local_test, has_the_remotes;
    super.check_phase(phase);
    foreach (requests.starts[i]) begin
      pattern_settings wanted =
          requests.starts[i].is_ours ? cfg.test_setup : of_the_remote;
      if (requests.starts[i].is_ours ? !overrides_local_settings : of_the_remote == null)
        continue;
      if (requests.starts[i].burst_ui != wanted.burst_ui) continue;
      if (requests.starts[i].is_ours) has_local_test = 1;
      else has_the_remotes = 1;
      lone_bursts.sample(32'(wanted.burst_ui) % WORD_UI, wanted.idle_ui != 0,
                         32'(wanted.burst_ui) > 2 * WORD_UI,
                         !requests.starts[i].is_ours);
    end
    if (overrides_local_settings && !has_local_test || of_the_remote != null && !has_the_remotes)
      `uvm_error("single_burst", $sformatf(
          "expected a test of each side in use, actual %0d and %0d", has_local_test,
          has_the_remotes))
    if (!stays_clean &&
        (overrides_local_settings && env.test_errors.irregular_patterns_changed[1] == 0 ||
         of_the_remote != null && env.test_errors.irregular_patterns_changed[0] == 0))
      `uvm_error("data_errors_injected", $sformatf(
          {"expected such a pattern with wrong UI on data for the tests of ",
           "each side in use, actual %0d for the design's and %0d for the remote's"},
          env.test_errors.irregular_patterns_changed[1],
          env.test_errors.irregular_patterns_changed[0]))
    `uvm_info("single_bursts", $sformatf(
        "%0d patterns with wrong data, Valid above its threshold in %0d",
        env.test_errors.patterns_spoiled, env.test_errors.valid_above),
        UVM_LOW)
  endfunction
endclass
