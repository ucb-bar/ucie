// Single bit errors in one pattern, close enough to the threshold that their
// number decides the test. The UI count starts at the first UI of the pattern
// and excludes idle time
class counted_errors extends uvm_object;
  // Planned errors for each UI, and the errors injected so far
  local lane_set_t planned[int unsigned];
  local lane_set_t struck[$];
  local int unsigned position;
  local bit is_armed;

  // Planned errors on Valid in the tests of Valid. Percentage of bursts with
  // errors in the first frame, which would otherwise be rare
  localparam int unsigned FIRST_FRAME_PERCENT = 20;
  localparam int unsigned TRIES_MOST = 100000;
  local bit valid_planned[int unsigned];
  local int unsigned valid_struck;

  // UI of the test at which errors were injected
  local lane_set_t struck_at[int unsigned];
  local bit valid_struck_at[int unsigned];

  // Limit of the design and not of the spec. The local Receiver detects the
  // first burst by the 8 UI before it, its first frame and the following UI.
  // Two errors in these UI may hide the burst, and a single error does so in
  // the few cases of hides_start(). The Receiver may count too many errors or
  // miss the first burst, and then the test fails. It must never count too few
  localparam int unsigned LAST_START_UI = 4;
  localparam int unsigned ANY_NUMBER = 1 << 24;
  local int unsigned overcount_most;
  local int unsigned burst_length;

  // For an injected fault that keeps the wrong start for the following bursts.
  // With an offset of one UI, two UI of each frame are wrong
  static bit keeps_wrong_start;
  local int unsigned right_bursts_from;
  local bit is_first_burst_off;

  // For an injected fault that counts no error in a burst with a wrong start
  static bit tolerates_start;
  local bit is_start_planned;
  local int unsigned ui_of_burst;

  // For an injected fault that ignores an error in the last frame of a burst
  static bit tolerates_end;
  local int skipped_ui = -1;

  // For two injected faults that count only the errors in the first words, or
  // only those after them
  static bit tolerates_later_words;
  static bit tolerates_first_words;
  local int unsigned valid_hidden;

  // Error in the idle time after a burst. The spec doesn't state that it
  // counts as an error of the pattern, so one is injected only where the test
  // allows it
  local bit is_idle_planned;
  local bit is_idle_struck;
  local int unsigned idle_position;
  local int unsigned idle_place;
  local int unsigned idle_ui_seen;

  // Valid is low in at least the last frame
  bit is_end_lost;

  // Valid was random before the pattern, so the start of the pattern is
  // ambiguous. Number of UI up to the last high UI of the noise, and of the low
  // UI after it
  bit has_leading_noise;
  int unsigned noise_ui;

  // Number of UI of the pattern that precede a late start
  int unsigned pattern_ahead_ui;
  int unsigned drop_ui;

  // Shorter bursts have no room for errors except at their start and end
  localparam int unsigned SHORT_BURST = 4 * GROUP_UI;

  // Value for no error before the pattern. Lower values are UI of the group
  // directly before the first frame
  localparam int unsigned NOT_AHEAD = GROUP_UI;
  local int unsigned noise_place_before_start = NOT_AHEAD;
  local bit is_leading_word_changed;

  // For an injected fault that takes the first high UI as the start
  static bit guesses_first_burst;

  // Whether Valid is wrong in the UI of the last take_ui() call
  bit is_valid_wrong;

  // For an injected fault that counts only the data Lanes
  static bit is_valid_above_threshold;


  // Number of errors planned on the first high UI of a frame, and on its last
  // high UI
  int unsigned edges_planned[2];
  int unsigned plans_abandoned;

  // Local PHY considers the burst finished once Valid was low for this
  // long. A later false high UI shortens the remaining postamble
  int unsigned low_ui_to_end;

  // Number of UI by which the remote's clock exceeds the required postamble
  int unsigned extra_postamble;

  // For an injected fault that adds up the errors of all Lanes
  static bit is_lane_sum_above_threshold;
  static bit is_above_threshold_with_valid;
  static bit is_twice_with_valid;

  // For an injected fault that compares a Lane that software masked
  static bit is_masked_lane_above_threshold;
  static bit is_masked_lane_constant;

  // For an injected fault that counts one error too many. Every Lane works and
  // has the maximum number of errors, so an additional error fails any of them
  static bit is_each_lane_full;

  // Working Lanes with the maximum number of errors
  static lane_set_t full_lanes;

  static function bit is_full_on_lane(int unsigned lane);
    return full_lanes[lane];
  endfunction

  // Lanes of an aggregate comparison that counted as many wrong UI as the
  // threshold allows
  static lane_set_t full_sum_lanes;

  // Errors for the design's Receiver, and whether its next comparison counts
  // a UI once for all Lanes
  static counted_errors at_design;
  static bit counts_any_lane;

  // Another error in this frame adds to the count. A UI that is wrong already
  // would become right, or it counts only once
  static function bit is_frame_clean(int unsigned lane, int unsigned first_ui);
    if (at_design == null) return 0;
    for (int unsigned ui = first_ui; ui < first_ui + GROUP_UI; ui++)
      if (at_design.planned.exists(ui) &&
          (counts_any_lane || at_design.planned[ui][lane])) return 0;
    return 1;
  endfunction

  // Name of the injected fault that misses an error where a single Lane has one
  // too many
  static string misses_one;
  local bit is_overrun;

  // For the injected faults at the end and at the start of a pattern. These
  // flags determine the result of the test that just ended
  static bit is_full_at_end;
  static bit is_above_threshold_by_loss;
  static bit is_above_threshold_in_noise;
  static bit has_lanes_with_noise;
  static bit is_above_threshold_after_start;
  static bit is_above_threshold_in_burst_group;

  // Only the total number of missing words shows that the test has to fail
  static bit is_above_threshold_in_words;
  static bit is_single_error_at_start;
  static bit has_clean_start;
  static lane_set_t failed_lanes_at_end;
  static bit is_still_running;
  static bit is_far_too_early;

  // In a local test Valid failed and each data Lane passed
  static bit fails_valid_only;
  static bit is_word_cut;

  // Words with a UI of the pattern that the local PHY hasn't delivered yet
  static int unsigned words_inside;
  static int unsigned ui_inside;

  // More errors than the threshold, with one word more missing before and after
  // the pattern than the PHY may hold, or with an idle word received before the
  // missing ones
  static bit is_above_threshold_by_one_word;
  static bit is_above_threshold_after_idle;

  // Errors before a late start and those after it are each within the
  // threshold, but their sum is not
  static bit is_above_threshold_in_sum;

  // Value of words_inside at the time of the remote's result request
  static int unsigned words_missing;

  // End was never detected although an idle word precedes it, or the PHY
  // model hides the lost end and the test isn't checked
  static bit is_end_inside;
  static bit is_end_hidden;

  // Test started with words in the PHY that contain a false start. For the
  // injected faults that fail a test, because such a test may fail without a
  // fault
  static bit is_after_stale_start;

  // Result was requested with a few UI missing, but the errors already
  // exceed the threshold
  static bit is_above_threshold_without_end;

  // Test started after a stale start, and the design can detect the start
  // of the pattern itself
  static bit is_stale_start_only;

  localparam int unsigned FAR_OVER = 8;
  localparam int unsigned PLACES_SHOWN = 8;

  // Test requires error-free UI at the end of the pattern
  bit are_last;

  // For an injected fault, later than any limit of a build allows
  localparam int unsigned LATE_MOST = 8 * WORD_UI;

  `uvm_object_utils(counted_errors)

  function new(string name = "");
    super.new(name);
  endfunction

  function void clear();
    planned.delete();
    struck.delete();
    struck_at.delete();
    valid_struck_at.delete();
    valid_planned.delete();
    valid_struck = 0;
    overcount_most = 0;
    burst_length = 0;
    valid_hidden = 0;
    is_end_lost = 0;
    has_leading_noise = 0;
    pattern_ahead_ui = 0;
    is_idle_planned = 0;
    is_idle_struck = 0;
    idle_ui_seen = 0;
    noise_place_before_start = NOT_AHEAD;
    is_leading_word_changed = 0;
    right_bursts_from = 0;
    is_first_burst_off = 0;
    is_start_planned = 0;
    skipped_ui = -1;
    is_valid_above_threshold = 0;
    position = 0;
    is_armed = 0;
    is_overrun = 0;
  endfunction

  function void arm();
    is_armed = 1;
  endfunction

  function void disarm();
    is_armed = 0;
  endfunction

  // More errors than the threshold allows, distributed over the Lanes so that
  // no Lane exceeds its own threshold
  function void spread(pattern_settings settings, lane_set_t lanes);
    int unsigned threshold = 32'(settings.error_threshold);
    int unsigned most = threshold * $countones(lanes);
    int unsigned wanted = threshold + 1;
    int unsigned places[$];
    int unsigned order[$] = shuffled(lanes);
    if (wanted + FAR_OVER < most && $urandom_range(1))
      wanted += $urandom_range(FAR_OVER, 1);
    if (most < wanted) return;
    places = draw_places(settings, wanted);
    foreach (places[i]) planned[places[i]][order[i % order.size()]] = 1;
  endfunction

  // As many errors as the threshold allows, each on several Lanes at once. With
  // all Lanes affected, each Lane is at its limit and one more error exceeds it
  function void overlap(pattern_settings settings, lane_set_t lanes);
    bit is_on_all = $urandom_range(1);
    int unsigned places[$] =
        draw_places(settings, 32'(settings.error_threshold));
    foreach (places[i]) begin
      int unsigned order[$] = shuffled(lanes);
      int unsigned count = is_on_all ? order.size() :
                                       $urandom_range(order.size(), 2);
      for (int unsigned k = 0; k < count && k < order.size(); k++)
        planned[places[i]][order[k]] = 1;
    end
  endfunction

  // One Lane has one error too many, and the others have the maximum number of
  // errors
  function void overrun(pattern_settings settings, lane_set_t lanes);
    int unsigned places[$] =
        draw_places(settings, 32'(settings.error_threshold) + 1);
    int unsigned order[$] = shuffled(lanes);
    is_overrun = order.size() > 1;
    foreach (places[i]) begin
      planned[places[i]][order[0]] = 1;
      if (i == 0) continue;
      for (int unsigned k = 1; k < order.size(); k++)
        planned[places[i]][order[k]] = 1;
    end
  endfunction

  // Errors on a Lane and on Valid, each within the threshold. Some UI have
  // both, and the number of UI with an error is at the threshold or one above
  // it
  function void overlap_valid(pattern_settings settings, lane_set_t lanes);
    int unsigned threshold = 32'(settings.error_threshold);
    int unsigned wanted = threshold + $urandom_range(1);
    int unsigned on_valid = $urandom_range(threshold, 1);
    int unsigned shared = $urandom_range(threshold - on_valid / 2);
    int unsigned places[$];
    int unsigned order[$] = shuffled(lanes);
    note_bursts(settings);
    if (shared > on_valid) shared = on_valid;
    if (wanted - on_valid + shared > threshold)
      shared = threshold + on_valid - wanted;
    places = draw_places_inside(settings, wanted);
    foreach (places[i]) begin
      if (i < on_valid) valid_planned[places[i]] = 1;
      if (i >= on_valid - shared)
        planned[places[i]][order[i % order.size()]] = 1;
    end
  endfunction

  // After the first frame, which a Receiver uses to find the pattern
  local function int_queue_t draw_places_inside(pattern_settings settings,
                                                int unsigned wanted);
    int unsigned length = 32'(settings.burst_ui);
    int_queue_t places;
    bit is_taken[int unsigned];
    while (places.size() < wanted) begin
      int unsigned place = $urandom_range(length - 1, 2 * GROUP_UI);
      if (is_taken.exists(place)) continue;
      is_taken[place] = 1;
      places.push_back(place);
    end
    return places;
  endfunction

  local function void note_bursts(pattern_settings settings);
    burst_length = 32'(settings.burst_ui);
  endfunction

  // Number of errors among the UI by which the first burst is detected
  local function int unsigned wrong_at_start();
    int unsigned wrong = 32'(noise_place_before_start != NOT_AHEAD);
    for (int unsigned ui = 0; ui <= GROUP_UI; ui++)
      wrong += 32'(valid_planned.exists(ui));
    return wrong;
  endfunction

  // Whether a single error hides a first burst that ends 8 UI into a word. The
  // UI before the pattern is UI -1. A word of one group is delivered before its
  // frame is complete, so in that case an error in any UI up to the first low
  // UI of the frame hides the burst
  local static function bit hides_start(pattern_settings settings, int ui);
    int unsigned burst_ui = 32'(settings.burst_ui);
    if (WORD_UI == GROUP_UI) return ui <= GROUP_UI / 2;
    if (burst_ui % WORD_UI != GROUP_UI) return 0;
    return ui inside {-1, burst_ui > GROUP_UI ? 0 : GROUP_UI / 2 - 1};
  endfunction

  function bit is_first_burst_hidden(pattern_settings settings);
    if (wrong_at_start() > 1) return 1;
    if (noise_place_before_start != NOT_AHEAD)
      return hides_start(settings, int'(noise_place_before_start) - GROUP_UI);
    for (int ui = 0; ui <= GROUP_UI; ui++)
      if (valid_planned.exists(ui)) return hides_start(settings, ui);
    return 0;
  endfunction

  function void plan_valid(pattern_settings settings, int unsigned wanted);
    int unsigned burst_ui = 32'(settings.burst_ui);
    int unsigned bursts = 32'(settings.iterations);
    int unsigned tries = 0;
    int unsigned edges_before[2] = edges_planned;
    note_bursts(settings);
    if (wanted > bursts * burst_ui / 2 ||
        settings.is_burst_mode && wanted > room_in(bursts, burst_ui)) return;
    while (valid_planned.num() < wanted) begin
      int unsigned place = $urandom_range(burst_ui - 1);
      int unsigned burst = $urandom_range(bursts - 1);

      // Pattern of few frames may have no room for the errors
      if (++tries > TRIES_MOST) begin
        valid_planned.delete();
        edges_planned = edges_before;
        plans_abandoned++;
        return;
      end
      if (happens(FIRST_FRAME_PERCENT)) place %= GROUP_UI;
      if (is_start(settings, burst, place) ||
          settings.is_burst_mode &&
          closes_gap(burst * burst_ui + place)) continue;
      if (!valid_planned.exists(burst * burst_ui + place) &&
          stretches_low(place)) edges_planned[place % GROUP_UI != 0]++;
      valid_planned[burst * burst_ui + place] = 1;
    end
  endfunction

  local function bit is_start(pattern_settings settings, int unsigned burst,
                              int unsigned place);
    int unsigned burst_ui = 32'(settings.burst_ui);
    int unsigned position = burst * burst_ui + place;
    return position <= GROUP_UI &&
           (wrong_at_start() != 0 || hides_start(settings, position));
  endfunction

  // One error in the last frame of a burst or in the idle time after it, and
  // the remaining ones inside bursts. After the last burst this requires a
  // clock that continues
  function void plan_valid_gap(pattern_settings settings, valid_error_place_e where,
                               int unsigned others, bit is_clock_free);
    int unsigned burst_ui = 32'(settings.burst_ui);
    bit takes_last = is_clock_free && where == ValidErrorPlaceIdle &&
                     $urandom_range(3) == 0;
    int unsigned behind = burst_ui * (takes_last ? 32'(settings.iterations) :
        $urandom_range(32'(settings.iterations) - 1, 1));
    int unsigned last_left;
    note_bursts(settings);
    if (where == ValidErrorPlaceEndOfBurst) begin
      last_left = $urandom_range(GROUP_UI, 1);
      valid_planned[behind - last_left] = 1;
    end
    if (where == ValidErrorPlaceIdle) begin
      is_idle_planned = 1;
      idle_position = behind;
      idle_place = $urandom_range(32'(settings.idle_ui) - 1);
    end
    others += valid_planned.num();
    while (valid_planned.num() < others) begin
      int unsigned place = $urandom_range(burst_ui - GROUP_UI - 1, GROUP_UI);
      int unsigned burst = $urandom_range(32'(settings.iterations) - 1);
      valid_planned[burst * burst_ui + place] = 1;
    end
    if (!tolerates_end || where != ValidErrorPlaceEndOfBurst ||
        valid_planned.num() != 32'(settings.error_threshold) + 1) return;
    skipped_ui = behind - last_left;
    `uvm_info("fault_injected", "valid_end_forgiven struck", UVM_LOW)
  endfunction

  // Valid is high for one UI after a pattern without bursts. A clock that stops
  // has to run long enough after that UI for the PHY to deliver it, because the
  // UI would otherwise precede the next pattern. The remote may send more
  // groups to flush such a PHY, and the UI then has to precede the same number
  // of words. Returns whether such a place exists
  function bit plan_after_pattern(pattern_settings settings,
                                   bit is_clock_free, int unsigned farthest,
                                   int unsigned drained_ui,
                                   int unsigned words_held,
                                   output int unsigned place);
    int unsigned clocked = clocked_ui() + drained_ui;
    int unsigned held = 1 + (drained_ui == 0 ? low_ui_to_end :
                                               words_held * WORD_UI);
    if (!is_clock_free) begin
      if (clocked < held) return 0;
      if (farthest > clocked - held) farthest = clocked - held;
    end
    place = $urandom_range(farthest);
    note_bursts(settings);
    is_idle_planned = 1;
    idle_position = 32'(settings.burst_ui);
    idle_place = place;
    return 1;
  endfunction

  // Number of UI after the pattern that are sampled in any case. A clock that
  // parks high withholds its last edge
  local function int unsigned clocked_ui();
    return HALF_RATE_POSTAMBLE + extra_postamble - 1;
  endfunction

  // Valid stays low from one frame of the pattern to its end
  function void plan_valid_loss(pattern_settings settings, int unsigned first);
    note_bursts(settings);
    is_end_lost = 1;
    for (int unsigned ui = first; ui < 32'(settings.burst_ui); ui++)
      if (ui % GROUP_UI < GROUP_UI / 2) valid_planned[ui] = 1;
  endfunction

  // Valid is random up to one UI of the pattern and correct from there on.
  // Valid may be low directly before that UI, as before a pattern. Where the
  // design looks for the start, Valid is either correct or has a single error
  // followed by the noise
  typedef enum int {ValidNoiseEndAnywhere, ValidNoiseEndAtCorrectStart,
      ValidNoiseEndAtSingleErrorStart} valid_noise_end_e;
  function void plan_valid_noise(pattern_settings settings,
                                 int unsigned first_right,
                                 int unsigned low_ui,
                                 int unsigned wrong_percent,
                                 valid_noise_end_e start);
    note_bursts(settings);
    valid_planned.delete();
    has_leading_noise = 1;
    pattern_ahead_ui = 0;
    for (int unsigned ui = start == ValidNoiseEndAnywhere ? 0 : GROUP_UI + 1;
         ui < first_right; ui++)
      if (ui + low_ui >= first_right ? ui % GROUP_UI < GROUP_UI / 2 :
                                       happens(wrong_percent))
        valid_planned[ui] = 1;
    if (start == ValidNoiseEndAtSingleErrorStart) valid_planned[$urandom_range(GROUP_UI)] = 1;
    noise_ui = first_right;
    while (noise_ui > 0 && !is_high_at(noise_ui - 1)) noise_ui--;
    drop_ui = first_right - noise_ui;
  endfunction

  // Noise, then this many UI of the pattern itself, then Valid low until the
  // late start
  function void plan_pattern_ahead(pattern_settings settings,
                                   int unsigned pattern_ui);
    int unsigned pattern_at = $urandom_range(2 * GROUP_UI - 1, GROUP_UI);
    int unsigned first_right =
        (pattern_at + pattern_ui + 3 * GROUP_UI - 1) / GROUP_UI * GROUP_UI;
    note_bursts(settings);
    valid_planned.delete();
    has_leading_noise = 1;
    pattern_ahead_ui = pattern_ui;
    noise_ui = 0;
    for (int unsigned ui = 0; ui < first_right; ui++) begin
      bit is_high = ui < pattern_at ? happens(PERCENT / 2) :
          ui < pattern_at + pattern_ui &&
          (ui - pattern_at) % GROUP_UI < GROUP_UI / 2;

      // First frame always contains errors
      if (ui inside {[GROUP_UI/2:GROUP_UI-1]}) is_high = 1;
      if (is_high) noise_ui = ui + 1;
      if (is_high != (ui % GROUP_UI < GROUP_UI / 2)) valid_planned[ui] = 1;
    end
    drop_ui = first_right - noise_ui;
  endfunction

  // Directly after a late start that two frames have confirmed. Returns whether
  // there is room
  function bit plan_after_start(pattern_settings settings,
                                 int unsigned wanted);
    int unsigned first = late_ui() + 2 * GROUP_UI;
    int unsigned last = first + 4 * wanted + GROUP_UI;
    int unsigned left = wanted;
    if (last > 32'(settings.burst_ui)) return 0;
    while (left > 0) begin
      int unsigned place = $urandom_range(last - 1, first);
      if (valid_planned.exists(place)) continue;
      valid_planned[place] = 1;
      left--;
    end
    return 1;
  endfunction

  // Valid is low in the idle time before the pattern
  local function bit is_high_at(int ui);
    if (ui < 0) return 0;
    return (ui % GROUP_UI < GROUP_UI / 2) != valid_planned.exists(ui);
  endfunction

  // Whether a Receiver may take this UI as the start. The preceding group, the
  // frame and the following UI contain at most one error
  function bit looks_like_start(int unsigned first);
    int unsigned wrong = 0;
    for (int ui = 0; ui <= 2 * GROUP_UI; ui++)
      wrong += 32'(is_high_at(int'(first) - GROUP_UI + ui) !=
                   (ui inside {[GROUP_UI:GROUP_UI*3/2-1], 2 * GROUP_UI}));
    return wrong <= 1;
  endfunction

  // Two idle groups precede each pattern, so two high UI in the earlier group
  // show a Receiver that it missed part of the pattern
  function bit has_consecutive_messages(int unsigned first);
    int unsigned high = 0;
    for (int ui = 0; ui < GROUP_UI; ui++)
      high += 32'(is_high_at(int'(first) - 2 * GROUP_UI + ui));
    return high > 1;
  endfunction

  // Whether Valid carried this many UI of the pattern anywhere before that UI,
  // with at most one error. A Receiver has then detected the start
  localparam int unsigned RECOGNIZED_UI = 32;
  function bit has_pattern_ahead(int unsigned start);
    for (int unsigned first = 0; first + RECOGNIZED_UI <= start; first++) begin
      int unsigned wrong = 0;
      for (int unsigned ui = 0; ui < RECOGNIZED_UI; ui++)
        wrong += 32'(is_high_at(first + ui) != (ui % GROUP_UI < GROUP_UI / 2));
      if (wrong <= 1) return 1;
    end
    return 0;
  endfunction

  // Maximum number of UI by which a Receiver may detect the start late
  function int unsigned late_ui();
    return noise_ui + drop_ui;
  endfunction

  // Valid is high for one UI after the last burst, where it has no effect on
  // the test. In the last test before data the PHY has to deliver that UI too,
  // because the UI would otherwise precede the first data frame. Returns
  // whether such a place exists and uses the requested place if there is one
  localparam int unsigned ANY = WORD_UI;
  function bit plan_after_last(pattern_settings settings, bit is_clock_free,
                                bit is_last_test, int unsigned wanted,
                                output int unsigned place);
    int unsigned places[$];
    for (int unsigned ui = 0; ui < WORD_UI; ui++)
      if (is_clock_free || !is_last_test || !keeps_wrong_ui(ui))
        places.push_back(ui);
    if (places.size() == 0) return 0;
    place = wanted == ANY ? places[$urandom_range(places.size() - 1)] : wanted;
    note_bursts(settings);
    is_idle_planned = 1;
    idle_position = 32'(settings.burst_ui) * 32'(settings.iterations);
    idle_place = place;
    return 1;
  endfunction

  local function bit keeps_wrong_ui(int unsigned place);
    return place + 1 + low_ui_to_end > clocked_ui();
  endfunction

  // Called for each idle UI between two frames
  function bit strikes_idle();
    bit strikes = is_armed && is_idle_planned && position == idle_position &&
                  idle_ui_seen == idle_place;
    idle_ui_seen++;
    is_idle_struck |= strikes;
    return strikes;
  endfunction

  // Two errors in one half of the first frame of a burst can look like idle
  // time, which no Receiver can distinguish
  local function bit closes_gap(int unsigned place);
    int unsigned frame = place / GROUP_UI;
    int unsigned frames = burst_length / GROUP_UI;
    int unsigned alone_in = GROUP_UI / 2;
    if (frame % frames != 0) return 0;
    for (int unsigned ui = 0; ui < alone_in; ui++)
      if (valid_planned.exists(place - place % alone_in + ui)) return 1;
    return 0;
  endfunction

  local static function int unsigned room_in(int unsigned bursts,
                                             int unsigned burst_ui);
    int unsigned gap_ui = 2 * GROUP_UI;
    return bursts * (burst_ui > gap_ui ? burst_ui - gap_ui : 1) / 2;
  endfunction

  // For a Receiver that finds each frame regardless of the errors. The first
  // and the last frame of the pattern stay correct
  function void plan_valid_inside(pattern_settings settings,
                                  int unsigned wanted);
    int unsigned length = 32'(settings.burst_ui) * 32'(settings.iterations);
    if (wanted > length / 2) return;
    while (valid_planned.num() < wanted)
      valid_planned[$urandom_range(length - GROUP_UI - 1, GROUP_UI)] = 1;
  endfunction

  // Errors at the start of one burst, with all other bursts correct. The
  // remainder of its first word may contain errors as well, for more UI than an
  // idle word
  function void plan_valid_start(pattern_settings settings, int unsigned burst,
                                 bit [LAST_START_UI:0] wrong,
                                 bit is_word_wrong);
    int unsigned first = burst * 32'(settings.burst_ui);
    note_bursts(settings);
    is_start_planned = 1;
    foreach (wrong[ui]) if (wrong[ui]) valid_planned[first + ui] = 1;
    if (is_word_wrong)
      for (int unsigned ui = LAST_START_UI + 1; ui < WORD_UI; ui++)
        valid_planned[first + ui] = 1;
    note_hidden_start(settings);
    if (tolerates_start &&
        valid_planned.num() > 32'(settings.error_threshold))
      `uvm_info("fault_injected", "valid_burst_forgiven struck", UVM_LOW)
    ui_of_burst = 32'(settings.burst_ui);

    // Test should pass, but fails with two more errors in each frame of a
    // later burst except the first one
    if (!keeps_wrong_start ||
        valid_errors_most(1) > 32'(settings.error_threshold) ||
        valid_planned.num() + 2 * (ui_of_burst / GROUP_UI - 1) *
            (32'(settings.iterations) - burst - 1) <=
        32'(settings.error_threshold)) return;
    right_bursts_from = first + ui_of_burst;
    `uvm_info("fault_injected", "start_kept struck", UVM_LOW)
  endfunction

  local function void note_hidden_start(pattern_settings settings);
    if (is_first_burst_hidden(settings)) overcount_most = ANY_NUMBER;
  endfunction

  // Single error where a burst is detected, or before the pattern, and the
  // remaining errors inside bursts
  function void plan_single_start(pattern_settings settings, int unsigned burst,
                                int unsigned place, int unsigned others);
    int unsigned burst_ui = 32'(settings.burst_ui);
    note_bursts(settings);
    is_start_planned = 1;
    if (place > GROUP_UI) noise_place_before_start = $urandom_range(GROUP_UI - 1);
    else valid_planned[burst * burst_ui + place] = 1;
    others += valid_planned.num();
    while (valid_planned.num() < others) begin
      bit is_short = burst_ui < SHORT_BURST;
      int unsigned next = $urandom_range(32'(settings.iterations) - 1,
                                         is_short ? 1 : 0) * burst_ui +
          (is_short ? $urandom_range(burst_ui - 1) :
                      $urandom_range(burst_ui - GROUP_UI - 1, GROUP_UI + 1));
      if (!closes_gap(next)) valid_planned[next] = 1;
    end
    note_hidden_start(settings);
    guess_first_burst(burst, place, 32'(settings.error_threshold));
  endfunction

  // Test should pass, but fails with two more errors in each other frame
  local function void guess_first_burst(int unsigned burst, int unsigned place,
                                        int unsigned threshold);
    int unsigned more = 2 * (burst_length / GROUP_UI - 1);
    if (guesses_first_burst && burst == 0 && place inside {[1:LAST_START_UI]} &&
        overcount_most == 0 && valid_planned.num() <= threshold &&
        valid_planned.num() + more > threshold + others_there()) begin
      is_first_burst_off = 1;
      `uvm_info("fault_injected", "first_burst_guessed struck", UVM_LOW)
    end
  endfunction

  // Planned errors that the wrong start would invert back
  local function int unsigned others_there();
    int unsigned count = 0;
    for (int unsigned ui = GROUP_UI; ui < burst_length; ui++)
      count += 32'(valid_planned.exists(ui));
    return count;
  endfunction

  // Called for each UI directly before a pattern
  function bit changes_leading_ui(int unsigned ui);
    bit strikes = is_armed && noise_place_before_start == ui;
    is_leading_word_changed |= strikes;
    return strikes;
  endfunction

  // First and the last high UI of a frame
  local static function bit stretches_low(int unsigned place);
    return place % GROUP_UI inside {0, GROUP_UI / 2 - 1};
  endfunction

  function int unsigned valid_errors();
    return valid_struck;
  endfunction

  // Maximum number of errors that the design may count
  function int unsigned valid_errors_most(bit is_before_start = 0);
    return overcount_most + (is_before_start ? valid_planned.num() : valid_struck);
  endfunction

  // Injected fault changes the result only where the remaining errors of
  // the test are within the threshold
  function void judge_tolerated(int unsigned threshold);
    if (valid_hidden == 0 || valid_errors() <= threshold ||
        valid_struck - valid_hidden > threshold) return;
    `uvm_info("fault_injected", {tolerates_later_words ?
        "valid_later_words_forgiven" : "valid_first_word_forgiven", " struck"},
        UVM_LOW)
  endfunction

  local function void hide_by_word();
    int unsigned place;
    if (burst_length == 0) return;
    place = position % burst_length;
    if (is_valid_wrong && (tolerates_later_words && place >= WORD_UI ||
                           tolerates_first_words && place < WORD_UI)) begin
      valid_hidden++;
      is_valid_wrong = 0;
    end
  endfunction

  // Lanes that receive an error in the next UI of the pattern
  function lane_set_t take_ui();
    lane_set_t wrong = '0;
    idle_ui_seen = 0;
    is_valid_wrong = is_armed && valid_planned.exists(position);
    valid_struck += 32'(is_valid_wrong);
    if (is_valid_wrong) valid_struck_at[position] = 1;
    if (is_armed) hide_by_word();
    if (tolerates_start && is_start_planned) is_valid_wrong = 0;
    if (position == skipped_ui) is_valid_wrong = 0;
    if (is_armed && right_bursts_from > 0 && position >= right_bursts_from &&
        position % ui_of_burst >= GROUP_UI)
      is_valid_wrong |= position % GROUP_UI inside {1, 2};
    if (is_armed && is_first_burst_off &&
        position inside {[GROUP_UI:burst_length-1]})
      is_valid_wrong |= position % GROUP_UI inside {1, 2};
    if (!is_armed) return wrong;
    if (planned.exists(position)) begin
      wrong = planned[position];
      struck.push_back(wrong);
      struck_at[position] = wrong;
      if (misses_one != "" && is_overrun && $onehot(wrong)) begin
        wrong = '0;
        `uvm_info("fault_injected", {misses_one, " struck"}, UVM_LOW)
      end
    end
    position++;
    return wrong;
  endfunction

  // Receiver loses the last whole frame first, especially after bursts or
  // with a count that cuts a frame
  function void note_what_decides(pattern_settings settings);
    int unsigned threshold = 32'(settings.error_threshold);
    int unsigned length = 32'(settings.burst_ui) * 32'(settings.iterations);
    int unsigned early_errors[DATA_LANES];
    is_full_at_end = is_idle_struck && valid_struck == threshold;
    is_above_threshold_by_loss = is_end_lost && valid_struck > threshold;
    is_above_threshold_in_noise = has_leading_noise && valid_struck > threshold &&
                       late_ui() / 2 > threshold && late_ui() > LATE_MOST;
    has_clean_start = has_leading_noise && !is_first_burst_hidden(settings) &&
                      !is_after_stale_start &&
                      settings.kind != PatternKindValid;
    is_single_error_at_start = has_leading_noise && !is_first_burst_hidden(settings) &&
                       !is_after_stale_start &&
                       wrong_at_start() == 1 && valid_struck <= threshold &&
                       settings.kind != PatternKindValid;
    failed_lanes_at_end = '0;
    foreach (planned[ui]) foreach (early_errors[lane])
      early_errors[lane] +=
          32'(planned[ui][lane] && ui < length - settings.frame_ui());
    foreach (early_errors[lane])
      failed_lanes_at_end[lane] = errors_on(lane) > threshold &&
                                early_errors[lane] <= threshold;
  endfunction

  // Whether the words that a PHY may hold contain a false start
  function bit has_late_start(int unsigned length);
    int unsigned held_ui_in_phy = 5 * WORD_UI;
    if (!has_leading_noise || length < 2 * held_ui_in_phy) return 0;
    for (int unsigned ui = length - held_ui_in_phy; ui < length; ui++)
      if (looks_like_start(ui)) return 1;
    return 0;
  endfunction

  function bit has_struck();
    return struck.size() != 0;
  endfunction

  // Whether an error is planned from this UI on
  function bit reaches(int unsigned first);
    foreach (planned[ui]) if (ui >= first) return 1;
    if (is_idle_planned) return 1;
    foreach (valid_planned[ui]) if (ui >= first) return !has_leading_noise;
    return 0;
  endfunction

  function bit is_empty();
    return planned.num() == 0 && valid_planned.num() == 0 &&
           !is_idle_planned && noise_place_before_start == NOT_AHEAD;
  endfunction

  function bit is_through();
    return struck.size() == planned.num() &&
           valid_struck == valid_planned.num() &&
           is_idle_struck == is_idle_planned &&
           is_leading_word_changed == (noise_place_before_start != NOT_AHEAD);
  endfunction

  function int unsigned errors_on(int unsigned lane);
    int unsigned errors = 0;
    foreach (struck[i]) errors += 32'(struck[i][lane]);
    return errors;
  endfunction

  // UI counts once, regardless of how many of these Lanes had an error in it
  function int unsigned wrong_ui(lane_set_t lanes, bit counts_valid = 0,
                                 int unsigned valid_from = 0,
                                 int unsigned end_at = '1);
    int unsigned count = 0;
    foreach (struck_at[ui])
      if (ui < end_at && ((struck_at[ui] & lanes) != 0 ||
          counts_valid && ui >= valid_from && valid_struck_at.exists(ui)))
        count++;
    if (counts_valid) foreach (valid_struck_at[ui])
      if (ui < end_at && ui >= valid_from && !struck_at.exists(ui)) count++;
    return count;
  endfunction

  function void note_full_sum(lane_set_t lanes, int unsigned threshold);
    int unsigned count = 0;
    foreach (struck_at[ui]) count += 32'((struck_at[ui] & lanes) != 0);
    full_sum_lanes = count == threshold ? lanes : '0;
  endfunction

  function int unsigned valid_errors_from(int unsigned first);
    valid_errors_from = 0;
    foreach (valid_struck_at[ui]) valid_errors_from += 32'(ui >= first);
  endfunction

  // Number of errors that a late start costs. The idle time after the pattern
  // replaces the missed frames, and each of those costs at most four UI
  function int unsigned valid_errors_missed(int unsigned first);
    int unsigned in_frame[int unsigned];
    valid_errors_missed = 0;
    foreach (valid_struck_at[ui])
      if (ui < first) begin
        int unsigned frame = ui / GROUP_UI;
        if (!in_frame.exists(frame)) in_frame[frame] = 0;
        if (in_frame[frame] == GROUP_UI / 2) continue;
        in_frame[frame]++;
        valid_errors_missed++;
      end
  endfunction

  function int unsigned valid_errors_before(int unsigned first);
    return valid_errors() - valid_errors_from(first);
  endfunction

  function lane_set_t failed_lanes_before(int unsigned first,
                                        int unsigned threshold);
    int unsigned errors[DATA_LANES];
    foreach (struck_at[ui]) if (ui < first)
      foreach (errors[lane]) errors[lane] += 32'(struck_at[ui][lane]);
    foreach (errors[lane]) failed_lanes_before[lane] = errors[lane] > threshold;
  endfunction

  function int unsigned lane_errors();
    int unsigned count = 0;
    foreach (struck[i]) count += $countones(struck[i]);
    return count;
  endfunction

  // Whether any UI had errors on several Lanes at once
  function bit has_shared_ui();
    foreach (struck[i]) if ($countones(struck[i]) > 1) return 1;
    return 0;
  endfunction

  function lane_set_t failed_lanes(int unsigned threshold);
    lane_set_t lanes = '0;
    foreach (lanes[lane]) lanes[lane] = errors_on(lane) > threshold;
    return lanes;
  endfunction

  virtual function string convert2string();
    return $sformatf(
        {"received %0d of %0d wrong UI on Lanes %04h, and %0d of %0d on Valid%s",
         "%s%s"},
        struck.size(), planned.num(), failed_lanes(0), valid_struck,
        valid_planned.num(), is_idle_planned ? $sformatf(
            " and one in the idle, UI %0d", idle_place) : "",
        noise_place_before_start != NOT_AHEAD ? " and one ahead of the pattern" : "",
        places_on_valid());
  endfunction

  // Each error as the number of the burst and the UI in it
  local function string places_on_valid();
    string places;
    if (burst_length == 0 || valid_planned.num() > PLACES_SHOWN) return "";
    foreach (valid_planned[ui])
      places = {places, $sformatf(" %0d:%0d", ui / burst_length,
                                  ui % burst_length)};
    return places == "" ? "" : {", in burst:UI", places};
  endfunction

  local function int_queue_t shuffled(lane_set_t lanes);
    int_queue_t order;
    foreach (lanes[lane]) if (lanes[lane]) order.push_back(lane);
    order.shuffle();
    return order;
  endfunction

  // Consecutive or random UI, sometimes including the first or the last UI of
  // the pattern
  local function int_queue_t draw_places(pattern_settings settings,
                                         int unsigned wanted);
    int_queue_t places;
    bit is_taken[int unsigned];
    int unsigned length = 32'(settings.burst_ui) * 32'(settings.iterations);
    int unsigned first;
    if (wanted > length) return places;
    first = are_last ? length - wanted : $urandom_range(length - wanted);
    if (!are_last) randcase
      1: first = 0;
      1: first = length - wanted;
      2: ;
      4: begin
        while (places.size() < wanted) begin
          int unsigned place = $urandom_range(length - 1);
          if (is_taken.exists(place)) continue;
          is_taken[place] = 1;
          places.push_back(place);
        end
        return places;
      end
    endcase
    for (int unsigned i = 0; i < wanted; i++) places.push_back(first + i);
    return places;
  endfunction
endclass
