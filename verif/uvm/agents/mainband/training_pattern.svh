// Generates a pattern UI by UI, by logical Lane. The clock isn't part of the
// pattern except for the one that tests the clock Lanes
class training_pattern extends uvm_object;
  pattern_settings settings;

  localparam int unsigned REPAIR_ITERATIONS = 128;
  localparam int unsigned REPAIR_ITERATION_UI = 48;
  localparam int unsigned REPAIR_CLOCK_UI = 32;
  localparam int unsigned LANE_ID_BITS =
      pattern_settings::LANE_ID_BITS;

  local lane_scrambler scrambler;
  local int unsigned position;

  `uvm_object_utils(training_pattern)

  function new(string name = "");
    super.new(name);
    scrambler = lane_scrambler::type_id::create("scrambler");
  endfunction

  static function training_pattern make(pattern_settings settings);
    training_pattern pattern = training_pattern::type_id::create("pattern");
    pattern.settings = settings;
    return pattern;
  endfunction

  function int unsigned length();
    if (settings.kind == PatternKindClockRepair)
      return REPAIR_ITERATIONS * REPAIR_ITERATION_UI;
    if (settings.is_burst_mode)
      return settings.iterations * (settings.burst_ui + settings.idle_ui);
    return settings.sent_ui();
  endfunction

  // Idle time after the last burst equals any other, and the clock may
  // already be stopped. The remainder of a frame that the count cut isn't
  // required
  function int unsigned length_to_last_burst();
    if (settings.kind != PatternKindClockRepair && !settings.is_burst_mode)
      return settings.named_ui();
    return length() - (settings.is_burst_mode ? settings.idle_ui : 0);
  endfunction

  function bit is_finished();
    return position >= length();
  endfunction

  // Every burst restarts its frames and its Lane IDs
  local function int unsigned place_in_burst();
    if (!settings.is_burst_mode) return position;
    return position % (settings.burst_ui + settings.idle_ui);
  endfunction

  function bit is_in_burst();
    return !settings.is_burst_mode || place_in_burst() < settings.burst_ui;
  endfunction

  // Lanes stay low after the end, which may be inside a group
  function lane_levels_s next_levels();
    lane_levels_s levels = '0;
    if (is_in_burst() && !is_finished()) levels = burst_levels();
    else if (settings.scrambles_idle) void'(scrambler.next_levels());
    position++;
    return levels;
  endfunction

  local function lane_levels_s burst_levels();
    lane_levels_s levels = '0;
    int unsigned place = place_in_burst();
    if (settings.kind == PatternKindClockRepair) return repair_levels();
    levels.valid = VALID_FRAME[place % GROUP_UI];
    if (settings.kind == PatternKindLfsr) levels.data = scrambler.next_levels();
    if (settings.kind == PatternKindLaneId)
      foreach (levels.data[lane])
        levels.data[lane] = lane_id_word(lane)[place % LANE_ID_BITS] ^
                            (settings.spoiled_lanes[lane] && is_spoiled(place));
    if (settings.lane_ids != null)
      foreach (levels.data[lane])
        levels.data[lane] ^= settings.lane_ids.is_wrong(lane, place);
    return levels;
  endfunction

  // UI on both sides of the good iterations are wrong, so the number of
  // good UI matches the iterations exactly. The last UI of each other iteration
  // is wrong too
  local function bit is_spoiled(int unsigned place);
    int unsigned iteration = place / LANE_ID_BITS;
    int unsigned first = settings.first_clean_iteration;
    int unsigned behind = first + settings.clean_iterations;
    if (settings.clean_iterations == 0) return 0;
    if (iteration >= first && iteration < behind) return 0;
    return place == behind * LANE_ID_BITS ||
           place % LANE_ID_BITS == LANE_ID_BITS - 1;
  endfunction

  local function lane_levels_s repair_levels();
    lane_levels_s levels = '0;
    int unsigned place = position % REPAIR_ITERATION_UI;
    if (place >= REPAIR_CLOCK_UI) return levels;
    levels.clock_p = !place[0];
    levels.clock_n = place[0];
    levels.track = !place[0];
    return levels;
  endfunction

  // 0101 in transmission order, before and after the number of the Lane
  static function bit [LANE_ID_BITS-1:0] lane_id_word(int unsigned lane);
    return {4'b1010, 8'(lane), 4'b1010};
  endfunction
endclass
