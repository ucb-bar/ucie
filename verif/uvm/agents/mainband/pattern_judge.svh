// Compares the samples of a Receiver with the pattern of the current test
class pattern_judge extends uvm_object;
  localparam int unsigned ITERATIONS_TO_DETECT = 16;

  // Valid is checked like a data Lane and follows them in the order
  localparam int unsigned JUDGED_LANES = DATA_LANES + 1;
  localparam int unsigned VALID_LANE = DATA_LANES;
  typedef bit [JUDGED_LANES-1:0] judged_set_t;

  // Detection requires a number of consecutive clean iterations, and comparison
  // limits the number of errors in the whole pattern
  bit needs_iterations;

  // From the choices of the remote
  bit counts_valid;

  // Lanes outside the active width aren't checked
  lane_set_t lanes = '1;

  local training_pattern expected;
  local pattern_settings settings;
  local bit has_begun;
  local int unsigned position;
  local int unsigned errors[JUDGED_LANES];
  local int unsigned aggregate_errors;

  // Errors between the count and the end of a frame that the count cuts
  local judged_set_t wrong_in_rest;
  local int unsigned first_wrong_ui;

  // UI with Valid high after the end of the pattern
  local int unsigned surplus_ui;
  local int unsigned iteration_ui;
  local int unsigned burst_position;
  local int unsigned clean_iterations[JUDGED_LANES];
  local judged_set_t wrong_in_iteration;
  local judged_set_t detected;

  `uvm_object_utils(pattern_judge)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart(pattern_settings settings, bit needs_iterations);
    this.settings = settings;
    this.needs_iterations = needs_iterations;
    expected = training_pattern::make(settings);
    has_begun = 0;
    position = 0;
    burst_position = 0;
    aggregate_errors = 0;
    wrong_in_rest = '0;
    surplus_ui = 0;
    first_wrong_ui = '1;
    wrong_in_iteration = '0;
    detected = '0;
    foreach (errors[lane]) begin
      errors[lane] = 0;
      clean_iterations[lane] = 0;
    end
    iteration_ui = settings.kind == PatternKindLaneId ?
                   training_pattern::LANE_ID_BITS : GROUP_UI;
  endfunction

  function bit is_complete();
    return expected == null || expected.is_finished();
  endfunction

  // Rise of Valid marks the first UI, because the clock may run long before
  function void take(lane_levels_s seen);
    lane_levels_s wanted;
    judged_set_t wrong;
    bit is_in_burst;
    if (has_begun && is_complete() && seen.valid) surplus_ui++;
    if (is_complete() || !has_begun && !seen.valid) return;
    has_begun = 1;
    if (seen.valid) skip_idle();
    is_in_burst = expected.is_in_burst();
    wanted = expected.next_levels();
    wrong[VALID_LANE] = seen.valid != wanted.valid;
    if (settings.kind != PatternKindValid)
      wrong[DATA_LANES-1:0] = (seen.data ^ wanted.data) & lanes;

    // Design completes a frame that the count cuts. No result depends on
    // that frame
    if (!settings.is_burst_mode &&
        position >= expected.length_to_last_burst()) begin
      wrong_in_rest |= wrong;
      wrong = '0;
    end
    count(wrong, is_in_burst);
  endfunction

  // Clock stops between two bursts, so most of the idle time isn't sampled.
  // The length of the idle time is checked at the pins
  local function void skip_idle();
    while (!expected.is_in_burst() && !expected.is_finished()) begin
      void'(expected.next_levels());
      position++;
    end
  endfunction

  local function void count(judged_set_t wrong, bit is_in_burst);
    if (wrong != 0) begin
      if (wrong[DATA_LANES-1:0] != 0 || counts_valid && wrong[VALID_LANE])
        aggregate_errors++;
      if (first_wrong_ui > position) first_wrong_ui = position;
      foreach (errors[lane]) if (wrong[lane]) errors[lane]++;
      wrong_in_iteration |= wrong;
    end
    position++;
    if (!is_in_burst) return;
    burst_position++;
    if (burst_position % iteration_ui != 0) return;
    foreach (clean_iterations[lane]) begin
      clean_iterations[lane] = wrong_in_iteration[lane] ? 0 :
                               clean_iterations[lane] + 1;
      if (clean_iterations[lane] >= ITERATIONS_TO_DETECT) detected[lane] = 1;
    end
    wrong_in_iteration = '0;
  endfunction

  virtual function string convert2string();
    return $sformatf(
        "%0d of %0d UI and %0d more, %s, first wrong UI %0d, errors %p",
        position, expected.length(), surplus_ui, settings.convert2string(),
        first_wrong_ui, errors);
  endfunction

  // Every deviation from the spec, including those that a threshold or the
  // number of iterations for a detection tolerates. This many UI of Valid were
  // inverted by the channel
  function judged_set_t wrong_lanes(int unsigned valid_spoiled = 0);
    judged_set_t wrong = '0;
    foreach (errors[lane]) wrong[lane] = errors[lane] + count_missing() > 0;
    wrong[VALID_LANE] = errors[VALID_LANE] + count_missing() != valid_spoiled;
    if (surplus_ui > 0 || !settings.is_burst_mode && !is_complete())
      wrong[VALID_LANE] = 1;
    return wrong | wrong_in_rest;
  endfunction

  function pattern_kind_e pattern_kind();
    return settings.kind;
  endfunction

  // UI that the test requested and that never arrived count as errors
  local function int unsigned count_missing();
    int unsigned needed = expected.length_to_last_burst();
    return position < needed ? needed - position : 0;
  endfunction

  local function judged_set_t passing_lanes();
    judged_set_t passing;
    int unsigned missing = count_missing();
    if (needs_iterations) return detected;
    foreach (errors[lane])
      passing[lane] = errors[lane] + missing <= settings.error_threshold;
    return passing;
  endfunction

  function bit valid_passes();
    judged_set_t passing = passing_lanes();
    return passing[VALID_LANE];
  endfunction

  function lane_set_t data_passes();
    judged_set_t passing = passing_lanes();
    return passing[DATA_LANES-1:0] | ~lanes;
  endfunction

  function bit all_pass();
    int unsigned missing = count_missing();
    if (settings.kind == PatternKindValid || counts_valid && !valid_passes())
      return valid_passes();
    if (settings.is_aggregate && !needs_iterations)
      return aggregate_errors + missing <= settings.error_threshold;
    return data_passes() == '1;
  endfunction
endclass
