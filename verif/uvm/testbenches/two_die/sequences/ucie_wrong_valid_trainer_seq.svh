// Tests with random settings and one wrong UI on Valid. The other die finds a
// pattern and each burst of it by Valid, so the error is placed where it could
// hide one of them:
// - LATER is in the last group of a burst, the idle time after it or the first
//   group of the next burst
// - FIRST is in the first group of the whole pattern
// - AHEAD is in the idle time before the pattern
// - BEHIND is in the idle time after a pattern without bursts. The other die
//   gets the length from the request, so the test passes in any case
// - TWICE has two wrong UI in the first group
//
// Test that tolerates a single error has to pass, whatever the idle time is.
// If it tolerates none, a test of Valid has to fail, and the data Lanes of any
// other test still have to pass. In a few cases no receiver can determine the
// start, see `unclear_start()`. There a test may fail, but no test of Valid may
// pass with more errors than its threshold.
//
// Gated clock has no edge ahead of a pattern. The PHY may still hold the last
// UI of the test before and deliver them first. A wrong UI after the last burst
// of one test can therefore appear ahead of the next one, which then gets no
// other error near its start. Where this isn't enough, a usual test in between
// flushes that UI.
class ucie_wrong_valid_trainer_seq extends ucie_burst_trainer_seq;
  typedef enum int {WrongUiPlaceLater, WrongUiPlaceFirst, WrongUiPlaceAhead, WrongUiPlaceBehind,
      WrongUiPlaceTwice} wrong_ui_place_e;
  typedef enum int {ValidShapeAny, ValidShapeSteady, ValidShapeLone,
      ValidShapeLeaves} valid_shape_e;
  typedef struct {
    int unsigned least;
    int unsigned most;
  } idle_range_t;

  localparam int GROUP_UI   = burst_settings::GROUP_UI;
  localparam int NUM_RANGES = 9;

  // PHY may add idle groups after a burst, if it delivers the last word
  // early. This needs some idle time, and the ranges cover all of it.
  localparam idle_range_t RANGES [NUM_RANGES] = '{
    '{0, 0}, '{1, 3}, '{4, 4}, '{5, 7}, '{8, 15}, '{16, 16}, '{17, 24},
    '{1, 24}, '{25, 200}};

  // Bursts of a single group, or with one in their last 32 UI, need this much
  // idle time
  localparam idle_range_t LONG_IDLE    = '{25, 200};
  localparam int          LATER_ROUNDS = 3;
  localparam int          TWICE_TESTS  = 4;

  // Tests of each kind with the error around the start
  localparam int START_TESTS  = 6;
  localparam int BEHIND_TESTS = 8;

  // Number of UI after the pattern in which the clock is guaranteed to run
  localparam int BEHIND_UI   = 200;
  localparam int GATED_UI    = 12;
  localparam int MOST_TRIES  = 100;
  localparam int MOST_ERRORS = 30;
  localparam int MOST_AHEAD  = 24;

  // Error ahead of the pattern is timed by the edges of the clock, each in
  // the middle of a UI
  localparam real FROM_EDGE = 0.55;
  localparam real HELD_UI   = 0.9;

  local bit spoiled;
  local bit unclear;

  // Error of the last test was after its last burst
  local bit      left_over;

  // Time from the message that clears the receiver to the first group
  local realtime start_delay;

  // Position of the error, in UI from the first one of the pattern
  local int      came_at;

  `uvm_object_utils(ucie_wrong_valid_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function bit runs(string part);
    return 0;
  endfunction

  // At a new rate the clock can still sample on the edge of Valid, where every
  // test fails. It is therefore centered before the tests, and a usual test
  // confirms this.
  virtual task train(ltsm_state_e state);
    bit passes;
    super.train(state);
    if (state == LtsmStateValTrainCenter) begin
      center_clock(state, VALID_ONLY);
      usual_test(state, VALID_ONLY, passes);
      if (passes) test_group(state, VALID_ONLY);
    end
    if (state == LtsmStateDataTrainCenter1) begin
      usual_test(state, data_and_valid(), passes);
      if (passes) test_group(state, data_and_valid());
    end
  endtask

  local task usual_test(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, output bit passes
  );
    test_result_t result;
    passes = 0;
    cfg.first_ui_vif[1 - log.die_index].clear();
    point_test(state, ClockPhaseCenter, result);
    if (log.taken_down || !result.valid) return;
    passes = (result.lanes & group) == group;
    if (!passes && cfg.first_ui_vif[1 - log.die_index].lost > 0)
      `uvm_error("usual_test_keeps_first_ui", $sformatf(
        {"expected no UI lost after an idle time of the clock in a usual test in ",
         "%s, the receiver lost %0d, got Lanes 0x%0h"}, state.name(),
        cfg.first_ui_vif[1 - log.die_index].lost, result.lanes & group))
    else if (!passes)
      `uvm_error("usual_test_passes", $sformatf(
        {"expected Lanes 0x%0h to pass a usual test in %s, actual 0x%0h, so no test ",
         "with a wrong Valid is conclusive here"}, group, state.name(),
        result.lanes & group))
  endtask

  local task test_group(ltsm_state_e state, bit [RESULT_LANES-1:0] group);
    int near_limit [2];
    for (int i = 0; i < LATER_ROUNDS * NUM_RANGES; i++)
      try_one(state, group, WrongUiPlaceLater, RANGES[i % NUM_RANGES]);
    foreach (RANGES[i]) try_one(state, group, WrongUiPlaceLater, RANGES[i], .strict(1));
    repeat (BEHIND_TESTS)
      try_one(state, group, WrongUiPlaceBehind, RANGES[0], ValidShapeSteady);

    // Each UI of the first group, for bursts and without a gap
    for (int i = 0; i < 2 * GROUP_UI; i++)
      try_one(state, group, WrongUiPlaceFirst, any_range(), i % 2 != 0 ?
          ValidShapeSteady : ValidShapeAny,
              .first_at(i / 2));
    for (int i = 0; i < 2 * GROUP_UI; i++) begin
      valid_shape_e shape = i % 2 != 0 ? ValidShapeLone : ValidShapeLeaves;
      try_one(state, group, WrongUiPlaceFirst, LONG_IDLE, shape, .first_at(i / 2));
      try_one(state, group, WrongUiPlaceLater, LONG_IDLE, shape, .strict(i >= GROUP_UI));
    end
    if (group == VALID_ONLY)
      repeat (TWICE_TESTS)
        try_one(state, group, WrongUiPlaceTwice, any_range(),
                $urandom_range(1) ? ValidShapeSteady : ValidShapeAny);

    // Not every error is close to the start, so the tests continue until enough
    // of them were
    if (!clock_is_gated())
      for (int i = 0; i < MOST_TRIES && !log.taken_down; i++) begin
        bit steady = near_limit[1] < near_limit[0];
        if (near_limit[0] >= START_TESTS && near_limit[1] >= START_TESTS) break;
        try_one(state, group, WrongUiPlaceAhead, RANGES[i % NUM_RANGES],
                steady ? ValidShapeSteady : i % 4 == 0 ? ValidShapeLone : ValidShapeAny);
        near_limit[steady] += came_at < 0 && came_at >= -MOST_AHEAD;
      end
    allow(0);
    if (!clock_is_gated() && !log.taken_down &&
        (near_limit[0] < START_TESTS || near_limit[1] < START_TESTS))
      `uvm_error("wrong_valid_case", $sformatf(
        "%0d and %0d errors were just ahead of a pattern, expected %0d each",
        near_limit[0], near_limit[1], START_TESTS))
  endtask

  // Constant array with a random index as the argument of a task isn't safe.
  // VCS then draws the index separately for each member and mixes two of the
  // ranges.
  local function idle_range_t any_range();
    int range_index = $urandom_range(NUM_RANGES - 1);
    return RANGES[range_index];
  endfunction

  local function void draw_test(
    output burst_settings settings, input bit valid_only,
    input idle_range_t range, input valid_shape_e shape
  );
    if (shape == ValidShapeLone) range = LONG_IDLE;
    settings              = burst_settings::type_id::create("settings");
    settings.valid_only   = valid_only;
    settings.own          = 1;
    settings.lone_group   = shape == ValidShapeLone;
    settings.leaves_group = shape == ValidShapeLeaves;

    // Position at which the remaining UI will appear isn't known
    settings.fills_more = left_over;
    settings.in_range   = shape != ValidShapeSteady;
    settings.least_idle = range.least;
    settings.most_idle  = range.most;
    if (shape == ValidShapeSteady) settings.only_kind = "steady";
    if (!settings.randomize())
      `uvm_fatal("randomize_failed", "no settings for a test with a wrong Valid")
  endfunction

  // Error is in the last group of a burst, or for a test that tolerates
  // errors also in the idle time after it. The spec doesn't define whether an
  // idle UI counts as an error. A remaining UI is already an error at the
  // start.
  local function void draw_later(
    burst_settings settings, bit strict, output int burst, output int wrong_ui
  );
    int first   = left_over && settings.burst <= WORD_UI ? 1 : 0;
    int last_ui = settings.burst - 1;
    burst = $urandom_range(settings.iterations - 1, first);
    if (!strict) last_ui += settings.idle;
    if (!strict && burst < settings.iterations - 1) last_ui += GROUP_UI;
    wrong_ui    = $urandom_range(last_ui, settings.burst - GROUP_UI);
  endfunction

  // Returns whether the start of the pattern may be missed, with the error in
  // this UI of the first burst. Two errors around the start look like another
  // start. A burst of a single group has no later group to identify it. The
  // same applies to a last group that is alone in its 32 UI.
  local function bit unclear_start(
    burst_settings settings, wrong_ui_place_e place, int wrong_ui
  );
    if (place == WrongUiPlaceTwice) return 1;
    if (settings.burst == GROUP_UI && settings.kind == burst_settings::BurstKindSteady)
      return wrong_ui >= -GROUP_UI && wrong_ui <= GROUP_UI;
    if (settings.burst == GROUP_UI) return wrong_ui inside {-1, 3};
    if (settings.burst % WORD_UI == GROUP_UI) return wrong_ui inside {-1, 0};
    return 0;
  endfunction

  local task try_one(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, wrong_ui_place_e place,
    idle_range_t range, valid_shape_e shape = ValidShapeAny, bit strict = 0, int first_at = 0
  );
    burst_settings         settings;
    test_result_t          result;
    bit [RESULT_LANES-1:0] judged   = group;
    bit [RESULT_LANES-1:0] wanted   = strict ? group & ~VALID_ONLY : group;
    int unsigned           errors   = 0;
    int                    burst    = 0;
    int                    wrong_ui = first_at;
    int                    ahead    = $urandom_range(MOST_AHEAD, 1);
    int                    from     = 0;
    int                    into;
    string                 description;
    if (left_over && (place != WrongUiPlaceLater || shape inside {ValidShapeLone,
        ValidShapeLeaves}))
      point_test(state, ClockPhaseCenter, result);
    if (place != WrongUiPlaceLater || shape inside {ValidShapeLone, ValidShapeLeaves})
        left_over = 0;
    if (log.taken_down) return;
    if (!strict) errors = 1;
    if (!strict && place != WrongUiPlaceTwice && $urandom_range(3))
      errors = $urandom_range(MOST_ERRORS, 1);

    // Only the UI of the pattern are compared, so errors after them never count
    if (place == WrongUiPlaceBehind && $urandom_range(1)) errors = 0;

    // In a test of the data the spec requires each Lane to be compared. It
    // doesn't define that an error on Valid also has to fail such a test.
    if (strict && group != VALID_ONLY) judged = wanted;
    draw_test(settings, group == VALID_ONLY, range, shape);
    if (place == WrongUiPlaceLater) draw_later(settings, strict, burst, wrong_ui);
    if (place == WrongUiPlaceBehind)
      wrong_ui = settings.burst +
           $urandom_range(clock_is_gated() ? GATED_UI : BEHIND_UI);

    // Position refers to the last group of a burst, or to the first one of
    // all
    into = wrong_ui;
    if (place inside {WrongUiPlaceLater, WrongUiPlaceBehind}) begin
      from  = settings.burst / GROUP_UI * (burst + 1) - 1;
      into -= settings.burst - GROUP_UI;
    end
    allow(errors);
    write_setup(settings.request());
    override_on(settings.request());
    if (place == WrongUiPlaceAhead && start_delay == 0) measure_start(state);
    spoiled = 0;
    cfg.first_ui_vif[1 - log.die_index].clear();
    fork begin
      fork
        case (place)
          WrongUiPlaceAhead:   turn_ahead(ahead);
          WrongUiPlaceTwice:   turn_twice();
          default: turn_valid(from, into, spoiled);
        endcase
      join_none
      point_test(state, ClockPhaseCenter, result);
      disable fork;
    end join
    cfg.link_cfg[log.die_index].link_vif.noise_valid = 0;
    override_off();
    left_over = clock_is_gated() && place inside {WrongUiPlaceLater, WrongUiPlaceBehind} &&
                burst == settings.iterations - 1 && wrong_ui >= settings.burst;
    if (place == WrongUiPlaceAhead) wrong_ui = came_at;
    unclear = burst == 0 && unclear_start(settings, place, wrong_ui);
    if (unclear) begin
      wanted = '0;
      judged = group == VALID_ONLY && (strict || place == WrongUiPlaceTwice) ? group : '0;
    end
    description = $sformatf("%s, UI %0d of burst %0d wrong on Valid, %0d allowed",
                     settings.convert2string(), wrong_ui, burst, errors);
    if (place == WrongUiPlaceTwice) description = {description, ", and one more after it"};
    `uvm_info("wrong_valid", $sformatf("%s in %s, Lanes that pass 0x%0h%s", description,
      state.name(), result.lanes, unclear ? ", start unclear" : ""), UVM_LOW)
    if (!result.valid) return;
    if (!spoiled)
      `uvm_error("wrong_valid_case", {"the pattern was too short for ", description})
    else if ((result.lanes & judged) != wanted &&
             first_ui_explains(result.lanes & judged, wanted, errors,
                               burst == 0 && wrong_ui >= -GROUP_UI && wrong_ui <= GROUP_UI))
      `uvm_error("usual_test_keeps_first_ui", $sformatf(
        {"expected no UI lost after an idle time of the clock in %s with %s, the ",
         "receiver lost %0d in %0d bursts, got Lanes 0x%0h"}, state.name(), description,
        cfg.first_ui_vif[1 - log.die_index].lost,
        cfg.first_ui_vif[1 - log.die_index].rests, result.lanes & judged))
    else if ((result.lanes & judged) != wanted)
      `uvm_error("wrong_valid_result", $sformatf(
        "expected Lanes 0x%0h of 0x%0h to pass in %s with %s, actual 0x%0h", wanted, judged,
        state.name(), description, result.lanes & judged))
  endtask

  // Receiver that samples late loses the first UI of a burst after an idle
  // time of the clock. This is a limit of the PHY and explains a failed test in
  // two cases only. Either the lost UI and the wrong one exceed the threshold,
  // or both are around the start, which can't be found then. In both cases the
  // PHY has to have delivered every other UI.
  local function bit first_ui_explains(
    bit [RESULT_LANES-1:0] actual_lanes, bit [RESULT_LANES-1:0] wanted,
    int unsigned allowed, bit near_start
  );
    virtual first_ui_if first_ui_vif = cfg.first_ui_vif[1 - log.die_index];
    if ((actual_lanes & ~wanted) != 0) return 0;
    if (first_ui_vif.misfits > 0 || first_ui_vif.words == 0 || first_ui_vif.lost == 0) return 0;
    return first_ui_vif.lost + 1 > allowed || (near_start && first_ui_vif.first_lost > 0);
  endfunction

  // Two wrong UI in the first group
  local task turn_twice();
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    realtime        ui       = link_ui();
    int             first    = $urandom_range(GROUP_UI - 2);
    int             second   = $urandom_range(GROUP_UI - 1, first + 1);
    @(posedge link_vif.tx_valid);
    #((first + INTO_UI) * ui);
    link_vif.cut_in_pattern = 1;
    for (int i = first; i <= second; i++) begin
      link_vif.noise_valid = i == first || i == second;
      #(ui);
    end
    link_vif.noise_valid = 0;
    spoiled = 1;
  endtask

  // Good test measures the time from its last message to the start of the
  // pattern
  local task measure_start(ltsm_state_e state);
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    test_result_t   result;
    fork begin
      fork
        begin
          @(link_vif.t_pattern);
          @(posedge link_vif.tx_valid);
          start_delay = $realtime - link_vif.t_pattern;
        end
      join_none
      point_test(state, ClockPhaseCenter, result);
      disable fork;
    end join
  endtask

  // Start varies by some UI in each test, so the position is measured and
  // may also be slightly inside the pattern. The next try uses the start of
  // this one.
  local task turn_ahead(int ahead);
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    realtime        ui       = link_ui();
    realtime        wait_for, middle, begun;
    @(link_vif.t_pattern);
    wait_for = start_delay - (ahead + 1) * ui;
    fork
      begin
        @(posedge link_vif.tx_valid);
        begun = $realtime;
      end
      begin
        if (wait_for > 0) #(wait_for);
        @(link_vif.tx_clk_p);
        middle = $realtime + ui;
        #(FROM_EDGE * ui);
        link_vif.cut_in_pattern = 1;
        link_vif.noise_valid    = 1;
        #(HELD_UI * ui);
        link_vif.noise_valid    = 0;
      end
    join
    came_at     = int'($floor((middle - begun) / ui));
    start_delay = begun - link_vif.t_pattern;
    `uvm_info("wrong_valid", $sformatf(
      "the pattern began %0.3f ns after the request", start_delay / 1ns),
      UVM_HIGH)
    spoiled = 1;
  endtask
endclass
