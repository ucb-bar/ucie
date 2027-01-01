// Samples of the clock Lanes and Track that replace the received ones. A Lane
// is good all the time, good for some consecutive whole iterations, always
// wrong, or static. The first iteration starts with a word, so with an
// iteration of 48 UI the others begin at any multiple of 16 UI of a longer
// word, and each Lane has a separate position
class clock_lane_script extends uvm_object;
  typedef enum int {ClockLaneConditionGood, ClockLaneConditionInitiallyGood,
      ClockLaneConditionAlwaysWrong, ClockLaneConditionDead} clock_lane_condition_e;

  localparam int unsigned LANES = 3;
  localparam int unsigned ITERATION_UI = training_pattern::REPAIR_ITERATION_UI;
  localparam int unsigned CLOCK_UI = training_pattern::REPAIR_CLOCK_UI;

  // Remote sends 128 iterations, and the last words of the pattern may not
  // reach the design
  localparam int unsigned FIRST_MOST = 100;

  localparam int unsigned STEP_UI_MOST = ITERATION_UI - CLOCK_UI;
  localparam int unsigned STEP_UI =
      WORD_UI < STEP_UI_MOST ? WORD_UI : STEP_UI_MOST;

  // Number of different start positions of an iteration within a word. They
  // repeat once an iteration starts with a word again
  localparam int unsigned PLACES =
      (WORD_UI < STEP_UI_MOST ? ITERATION_UI : 3 * WORD_UI) / STEP_UI;

  clock_lane_condition_e  condition[LANES];
  int unsigned good_iterations[LANES];

  // UI from the first word with the remote's pattern to the first good
  // iteration
  int unsigned begins_at[LANES];
  bit          failed_level[LANES];

  // UI with an error in an iteration that isn't completely good
  local int unsigned wrong_ui[LANES];

  `uvm_object_utils(clock_lane_script)

  function new(string name = "");
    super.new(name);
  endfunction

  function void draw_place(int unsigned lane);
    begins_at[lane] = $urandom_range(FIRST_MOST * ITERATION_UI / STEP_UI,
                                     ITERATION_UI / STEP_UI) * STEP_UI;
    failed_level[lane] = $urandom_range(1);
  endfunction

  function int unsigned place(int unsigned lane);
    return begins_at[lane] / STEP_UI % PLACES;
  endfunction

  function bit is_detected(int unsigned lane);
    return condition[lane] == ClockLaneConditionGood ||
           condition[lane] == ClockLaneConditionInitiallyGood &&
           good_iterations[lane] >= pattern_judge::ITERATIONS_TO_DETECT;
  endfunction

  // UI on both sides of the good iterations are wrong, so the number of
  // good UI matches the iterations exactly
  function bit level_at(int unsigned lane, int unsigned ui);
    int unsigned place = (ui + ITERATION_UI - begins_at[lane] % ITERATION_UI) %
                         ITERATION_UI;
    int unsigned behind = begins_at[lane] +
                          good_iterations[lane] * ITERATION_UI;
    bit level = place < CLOCK_UI && !place[0];
    if (condition[lane] == ClockLaneConditionDead) return failed_level[lane];
    if (condition[lane] == ClockLaneConditionGood) return level;
    if (place == 0) wrong_ui[lane] = $urandom_range(ITERATION_UI - 1);
    if (condition[lane] == ClockLaneConditionInitiallyGood) begin
      if (ui >= begins_at[lane] && ui < behind) return level;
      if (ui + 1 == begins_at[lane] || ui == behind) return !level;
    end
    return level ^ (place == wrong_ui[lane]);
  endfunction

  virtual function string convert2string();
    string text = "";
    foreach (condition[lane])
      text = {text, $sformatf("%s%s %0d from place %0d", lane == 0 ? "" : ", ",
                              condition[lane].name(), good_iterations[lane],
                              place(lane))};
    return text;
  endfunction
endclass
