// Each choice that the spec leaves to the remote. A test randomizes them from
// the seed or selects the fastest settings
class remote_choices extends uvm_object;
  // Capabilities that the remote reports in the parameter exchange
  rand data_rate_e maximum_rate;
  rand bit [4:0]   voltage_swing;
  rand bit [1:0]   module_id;
  rand bit         requests_running_clock;
  rand bit         requests_quarter_rate;
  rand bit         is_x8;
  rand bit         has_sideband_extensions;
  rand bit         adjusts_at_runtime;

  // Used only by draw_independent(), so that no other random value of a seed
  // depends on it
  local int local_seed;
  local bit has_local_seed;
  localparam int unsigned PATIENCE_NS_MOST = 2000;

  // Sideband Receivers that detected the pattern, which has no meaning
  // without spare Lanes
  rand bit [3:0]   sideband_result;

  // Test may send this message with an undefined source
  sideband_msg_e misrouted_message = SidebandMsgUndefined;

  // Time for which the remote's software pauses the training at the start of
  // MBTRAIN.VALVREF or at the end of MBINIT.PARAM. No time limit of the
  // training counts during a pause
  bit              is_paused;
  bit              pauses_in_training;

  // Reported state of the spare clock Lane, which the package doesn't have
  rand bit         reports_extra_clock;

  // Which of the two codes the remote sends when all Lanes of an x8 link are
  // good
  rand bit         names_x8_as_all;

  // Whether only the code for sixteen Lanes means that all Lanes are good, so
  // that the code for eight Lanes is a narrower link on an x8 module too
  rand bit         takes_x8_as_degraded;

  // Interpretation of the rule for a full-width Transmitter with a narrower
  // remote
  rand bit         narrows_at_once;

  // Whether the remote ignores a test that is requested after its own end
  // request
  rand bit         is_done_with_tests_at_end;

  // Delay before each response and each request of the remote, in nanoseconds
  random_delay     answer_delay;
  random_delay     request_delay;

  // Whether the remote starts a training without a trigger from the design, and
  // its delay before that
  rand bit         starts_training;

  // Test requires a response in MBINIT.PARAM that no pair of dies can
  // operate with
  bit              answers_parameter_mismatch;
  random_delay     start_delay;

  // Percentage of data bytes with the value zero, and percentage of words with
  // Valid low between their parts. Each part of 8 UI has a separate frame
  int unsigned     zero_byte_percent;
  int unsigned     split_word_percent;

  // Percentage by which the remote exceeds the minimum residency in a state
  // without progress
  rand int unsigned extra_residency_percent;

  // Minimum number of tests in a training step where the spec requires one or
  // more, or none
  rand int unsigned fewest_tests;
  rand int unsigned most_tests;
  rand int unsigned sweep_percent;
  rand int unsigned most_sweep_steps;
  rand bit [15:0]   error_threshold;

  // How often a test of data counts the errors of all Lanes together
  rand int unsigned aggregate_percent;

  // The same in REPAIRMB, which compares each Lane regardless of this bit. Only
  // a remote in a debug mode sets the bit there
  int unsigned aggregate_detection_percent;

  // Percentage of steps for tuning the design's Transmitter in which the
  // remote's Receiver reports failing Lanes. Only the tuner uses this result
  int unsigned low_result_percent;

  // Settings of the remote's software that override those of the states, or
  // null
  pattern_settings  debug_settings;

  // Length of the remote's tests of Valid, or 0 for the usual length
  bit [15:0]        debug_valid_ui;

  // Remote completes the last frame of a pattern when the count cuts it
  bit               fills_frames;

  // Whether an error on Valid fails a test of all Lanes and counts in the
  // aggregate result. The spec doesn't define this
  bit               counts_valid;

  // For a pattern without bursts, the remote requests the result this long
  // before the end of the pattern, which violates the spec. Alternatively it
  // requests the result after the count while the pattern continues for this
  // long
  int unsigned      early_request_ns;
  int unsigned      runs_on_ns;

  // Remote's tests of Valid use the same bursts as its other tests
  bit               sends_valid_in_bursts;

  // Separate settings for the tests of Valid, or null
  pattern_settings  valid_settings;

  // Whether a free-running clock has idle UI directly before each pattern that
  // a test may inject errors into. Without a clock these UI aren't sampled
  bit               shows_leading_ui;

  // Single patterns, each followed by a message, before the remote starts its
  // sideband correctly
  int unsigned      single_patterns;

  // Remote's Receiver ignores messages for this long after the pattern, so
  // it misses the first ones of the design and sends its own late
  realtime          deaf_time;

  // Delays between the early messages of the remote in SBINIT and its done
  // request, and between that request and its response
  realtime          done_delay;
  realtime          done_answer_delay;

  // Response that precedes its request in SBINIT is ignored. The spec
  // requires the module to send the request and then wait for the response
  bit               forgets_early_answers;

  // Newer die reports a higher rate than the design supports, and the setting
  // above is then the design's highest rate
  data_rate_e       fastest_rate = DataRate32Gt;
  bit               scrambles_idle;

  // Number of consecutive good iterations while the design searches for the
  // Lane IDs, or 0 for all of them, the affected Lanes, and the state of the
  // two that do this. Fewer iterations than a detection needs are a fault of
  // the remote
  int unsigned      clean_iterations;
  lane_set_t        spoiled_lanes = '1;
  int unsigned      first_clean_iteration;
  training_state_e  detection_state = StateMbInitRepairMb;

  // Good iterations of each Lane in that state, or null
  lane_id_script    id_script;

  // Low time before a message with data and between its header and data, in
  // UI. The spec defines only the minimum
  rand int unsigned longest_header_gap;

  // Low time between header and data if a test sets it, otherwise 0
  int unsigned      fixed_data_gap;

  // Duration of the remote's clock path calibration and of its rate change
  random_delay      calibration_delay;
  random_delay      rate_change_delay;

  // Delay from the design's ready message to the pattern. Set by a test
  random_delay      pattern_delay;

  // Number of idle groups between two data transfers in ACTIVE
  random_delay      idle_groups;

  // Percentage of Retrains in which the remote's Lanes need repair, and in
  // which they need a lower rate
  rand int unsigned repair_percent;
  rand int unsigned speed_degrade_percent;

  // The remote requests a second repair from LINKSPEED or a Retrain and has no
  // width available there
  bit keeps_old_width_in_repair;

  // Delay from a failed check until the remote requests the end of the training
  realtime wait_limit_after_loss;

  // Additional delay of the response that ends a training
  realtime extra_end_delay;

  // In REPAIR, the time from the response to the code of the design until the
  // remote sends its own code
  realtime width_code_delay;

  // Residency of the remote in TRAINERROR, where its Adapter may still send
  // requests. "The exit from TRAINERROR to RESET is implementation specific"
  realtime rest_in_trainerror;

  // How often a Retrain leads into the next one, as if its software had changed
  // a setting for link tests in between
  rand int unsigned chained_retrain_percent;

  // Number of whole groups for which the clock continues after the required
  // postamble
  rand int unsigned extra_postamble_groups;

  // UI of low clock before the clock restarts after a high park
  rand int unsigned clock_low_ui;
  rand bit          parks_high_first;

  // Whether TCKN carries the clock repair pattern in the phase of TCKP or in
  // the opposite phase
  rand bit          repeats_phase_on_n;

  // Where Valid is driven only for its pattern, whether Valid is held low for
  // the postamble or released with the last UI
  rand bit          holds_valid_after_pattern;

  // Number of groups until the remote drives Valid low again after a release.
  // The longest delay exceeds each postamble
  rand int unsigned valid_release_groups;

  // Whether the data Lanes toggle between two transfers or hold their last bit
  rand bit          toggles_idle_lanes;

  localparam int unsigned SWING_CODES = 16;
  localparam int unsigned EXTRA_RESIDENCY_MOST = 50;
  localparam int unsigned TESTS_MOST = 3;
  localparam int unsigned SWEEP_STEPS_MOST = 6;
  localparam int unsigned EXTRA_POSTAMBLE_MOST = 8;
  localparam int unsigned VALID_RELEASE_MOST =
      EXTRA_POSTAMBLE_MOST + QUARTER_RATE_POSTAMBLE / GROUP_UI + 1;
  localparam int unsigned DEGRADE_PERCENT_MOST = 30;
  localparam int unsigned USUAL_DELAY_NS = 200;
  localparam int unsigned HEADER_GAP_LEAST = 32;
  localparam int unsigned HEADER_GAP_MOST = 256;
  localparam int unsigned IDLE_GROUPS_MOST = 64;

  constraint parameters_are_legal_c {
    maximum_rate inside {[DataRate4Gt:DataRate32Gt]};
    voltage_swing inside {[1:SWING_CODES]};

    // Only a die that supports one of the two highest rates may request it
    requests_quarter_rate -> may_run_quarter_rate(maximum_rate);
    has_sideband_extensions == 0;
  }

  // The other interpretation applies only to tests that select it
  constraint width_rule_is_literal_c {
    soft narrows_at_once == 0;
    soft takes_x8_as_degraded == 0;
    soft is_done_with_tests_at_end == 0;
  }

  constraint wait_limit_is_legal_c {
    extra_residency_percent <= EXTRA_RESIDENCY_MOST;
  }

  constraint tests_are_few_c {
    fewest_tests <= most_tests;
    most_tests <= TESTS_MOST;
    sweep_percent <= PERCENT;
    most_sweep_steps inside {[1:SWEEP_STEPS_MOST]};
    error_threshold dist {0 := 1, [1:64] :/ 2};
    aggregate_percent inside {0, PERCENT / 2, PERCENT};
  }

  constraint degrades_are_few_c {
    repair_percent <= DEGRADE_PERCENT_MOST;
    speed_degrade_percent <= DEGRADE_PERCENT_MOST;
    chained_retrain_percent <= DEGRADE_PERCENT_MOST;
  }

  constraint clock_is_legal_c {
    extra_postamble_groups dist {0 := 4, [1:EXTRA_POSTAMBLE_MOST] :/ 1};
    clock_low_ui inside {[1:GROUP_UI]};
    valid_release_groups <= VALID_RELEASE_MOST;
  }

  constraint header_gap_is_legal_c {
    longest_header_gap dist {HEADER_GAP_LEAST := 3,
                             [HEADER_GAP_LEAST+1:HEADER_GAP_MOST] :/ 1};
  }

  `uvm_object_utils_begin(remote_choices)
    `uvm_field_enum(data_rate_e, maximum_rate, UVM_DEFAULT)
    `uvm_field_int(voltage_swing, UVM_DEFAULT)
    `uvm_field_int(module_id, UVM_DEFAULT)
    `uvm_field_int(requests_running_clock, UVM_DEFAULT)
    `uvm_field_int(requests_quarter_rate, UVM_DEFAULT)
    `uvm_field_int(is_x8, UVM_DEFAULT)
    `uvm_field_int(has_sideband_extensions, UVM_DEFAULT)
    `uvm_field_int(adjusts_at_runtime, UVM_DEFAULT)
    `uvm_field_int(sideband_result, UVM_DEFAULT)
    `uvm_field_int(reports_extra_clock, UVM_DEFAULT)
    `uvm_field_int(names_x8_as_all, UVM_DEFAULT)
    `uvm_field_int(takes_x8_as_degraded, UVM_DEFAULT)
    `uvm_field_int(narrows_at_once, UVM_DEFAULT)
    `uvm_field_int(is_done_with_tests_at_end, UVM_DEFAULT)
    `uvm_field_object(answer_delay, UVM_DEFAULT)
    `uvm_field_object(request_delay, UVM_DEFAULT)
    `uvm_field_int(starts_training, UVM_DEFAULT)
    `uvm_field_int(counts_valid, UVM_DEFAULT)
    `uvm_field_object(start_delay, UVM_DEFAULT)
    `uvm_field_object(calibration_delay, UVM_DEFAULT)
    `uvm_field_object(rate_change_delay, UVM_DEFAULT)
    `uvm_field_object(idle_groups, UVM_DEFAULT)
    `uvm_field_int(extra_residency_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(fewest_tests, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(most_tests, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(sweep_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(most_sweep_steps, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(error_threshold, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(aggregate_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(repair_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(speed_degrade_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(chained_retrain_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(extra_postamble_groups, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(clock_low_ui, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(parks_high_first, UVM_DEFAULT)
    `uvm_field_int(repeats_phase_on_n, UVM_DEFAULT)
    `uvm_field_int(holds_valid_after_pattern, UVM_DEFAULT)
    `uvm_field_int(valid_release_groups, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(toggles_idle_lanes, UVM_DEFAULT)
    `uvm_field_int(longest_header_gap, UVM_DEFAULT | UVM_DEC)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
    answer_delay = random_delay::type_id::create("answer_delay");
    request_delay = random_delay::type_id::create("request_delay");
    start_delay = random_delay::type_id::create("start_delay");
    calibration_delay = random_delay::type_id::create("calibration_delay");
    rate_change_delay = random_delay::type_id::create("rate_change_delay");
    idle_groups = random_delay::type_id::create("idle_groups");
    pattern_delay = random_delay::type_id::create("pattern_delay");
  endfunction

  // One response behavior per run, from immediate to much slower than required.
  // A state with many messages still ends well before its timeout
  function void vary_times();
    random_delay delays[$] = '{answer_delay, request_delay, start_delay,
                               calibration_delay, rate_change_delay};
    foreach (delays[i]) begin
      delays[i].set_range(0, USUAL_DELAY_NS);
      delays[i].vary();
    end
    idle_groups.set_range(0, IDLE_GROUPS_MOST);
    idle_groups.vary(.may_be_slow(0));
  endfunction

  // Immediate responses, one test for each step that requires tests, and the
  // simplest link settings
  function void be_quickest();
    maximum_rate = DataRate4Gt;
    voltage_swing = 5'h01;
    module_id = 0;
    requests_running_clock = 0;
    requests_quarter_rate = 0;
    is_x8 = 0;
    has_sideband_extensions = 0;
    adjusts_at_runtime = 0;
    sideband_result = 1;
    reports_extra_clock = 0;
    names_x8_as_all = 0;
    starts_training = 1;
    extra_residency_percent = 0;
    fewest_tests = 1;
    most_tests = 1;
    sweep_percent = 0;
    most_sweep_steps = 1;
    error_threshold = 0;
    aggregate_percent = 0;
    repair_percent = 0;
    speed_degrade_percent = 0;
    chained_retrain_percent = 0;
    extra_postamble_groups = 0;
    clock_low_ui = GROUP_UI;
    parks_high_first = 0;
    repeats_phase_on_n = 0;
    holds_valid_after_pattern = 1;
    valid_release_groups = VALID_RELEASE_MOST;
    toggles_idle_lanes = 0;
    longest_header_gap = HEADER_GAP_LEAST;
  endfunction

  function int unsigned draw_test_count();
    return $urandom_range(most_tests, fewest_tests);
  endfunction

  function int unsigned draw_step_count();
    return $urandom_range(most_sweep_steps, 1);
  endfunction

  function retrain_encoding_e draw_retrain_encoding();
    if (happens(speed_degrade_percent)) return RetrainEncodingSpeedIdle;
    if (happens(repair_percent)) return RetrainEncodingRepair;
    return RetrainEncodingTxSelfCal;
  endfunction

  // Lane map of a complete module as the remote interprets the design's code
  function lane_map_e full_by(bit [2:0] code, lane_map_e full);
    return takes_x8_as_degraded && code != LaneMapAll ? LaneMapAll : full;
  endfunction

  function bit [2:0] code_of(lane_map_e map, bit is_x8);
    return is_x8 && map == LaneMapLowerHalf && names_x8_as_all ? LaneMapAll : map;
  endfunction

  function phy_parameters_s parameters();
    phy_parameters_s local_side = '0;
    local_side.maximum_rate = maximum_rate == DataRate32Gt ? fastest_rate :
                                                    maximum_rate;
    local_side.voltage_swing = voltage_swing;
    local_side.module_id = module_id;
    local_side.requests_running_clock = requests_running_clock;
    local_side.requests_quarter_rate = requests_quarter_rate;
    local_side.is_x8 = is_x8;
    local_side.has_sideband_extensions = has_sideband_extensions;
    local_side.adjusts_at_runtime = adjusts_at_runtime;
    return local_side;
  endfunction

  // Only Valid toggles in a test of Valid, so that test keeps its own pattern
  function pattern_settings settings_for(pattern_kind_e kind);
    pattern_settings settings = pattern_settings::continuous(kind);
    if (debug_settings != null && kind != PatternKindValid)
      settings.copy(debug_settings);
    if (kind == PatternKindValid && debug_valid_ui > 0)
      settings.burst_ui = debug_valid_ui;
    if (kind == PatternKindValid && sends_valid_in_bursts) begin
      settings.copy(valid_settings != null ? valid_settings : debug_settings);
      settings.kind = PatternKindValid;
    end
    settings.error_threshold = error_threshold;
    settings.is_aggregate = kind == PatternKindLfsr && happens(aggregate_percent);
    settings.scrambles_idle = scrambles_idle;
    return settings;
  endfunction

  // For a state in which a Lane passes after enough consecutive good
  // iterations. No message sets up the pattern of REVERSALMB, so that state
  // always uses the complete pattern
  function pattern_settings settings_for_detection(training_state_e state);
    pattern_settings settings = state == StateMbInitReversalMb ?
        pattern_settings::continuous(PatternKindLaneId) :
        settings_for(PatternKindLaneId);
    settings.error_threshold = 0;
    settings.is_aggregate = state == StateMbInitRepairMb &&
                            happens(aggregate_detection_percent);
    if (clean_iterations > 0 && detection_state == state &&
        !settings.is_burst_mode)
      settings.spoil_around(clean_iterations, spoiled_lanes,
                            first_clean_iteration);
    if (detection_state == state) settings.lane_ids = id_script;
    return settings;
  endfunction

  // Whether the design must report every Lane as failing in that state
  function bit is_undetectable(training_state_e state);
    return detection_state == state && clean_iterations inside
           {[1:pattern_judge::ITERATIONS_TO_DETECT-1]};
  endfunction

  function int unsigned draw_header_gap();
    return $urandom_range(longest_header_gap, HEADER_GAP_LEAST);
  endfunction

  function int unsigned draw_data_gap();
    return fixed_data_gap > 0 ? fixed_data_gap : draw_header_gap();
  endfunction

  // Exit of the remote from SBINIT to TRAINERROR with a message pending. Either
  // the remote finishes the message in progress and drops the following ones,
  // or it sends all of them in TRAINERROR. All have to be sent before RESET
  function bit finishes_before_trainerror();
    return draw_independent(1) == 0;
  endfunction

  // Time for which the remote still waits for the response to a TX adjust
  // request after it left ACTIVE. In half of the cases the remote finishes the
  // flow immediately
  function realtime draw_wait_limit();
    if (draw_independent(1) == 0) return 0;
    return draw_independent(PATIENCE_NS_MOST) * 1ns;
  endfunction

  local function int draw_independent(int most);
    if (!has_local_seed) local_seed = $get_initial_random_seed();
    has_local_seed = 1;
    return $dist_uniform(local_seed, 0, most);
  endfunction
endclass
