// PHY's detector for the clock repair pattern, one per Lane. The samples
// arrive at any UI offset, and the controller receives a reference pattern that
// is aligned to the words
class clock_repair_front_end extends uvm_object;
  localparam int unsigned ITERATION_UI = training_pattern::REPAIR_ITERATION_UI;
  localparam int unsigned CLOCK_UI = training_pattern::REPAIR_CLOCK_UI;
  localparam int unsigned CLOCK_LANES = 3;

  // Number of words after which the reference pattern repeats
  localparam int unsigned WORDS_PER_REPEAT = 3;

  local bit recent[CLOCK_LANES][$];
  local int unsigned grid_ui;

  // UI since the first word with the remote's pattern
  local bit has_begun;
  local int unsigned script_ui;

  `uvm_object_utils(clock_repair_front_end)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    foreach (recent[lane]) recent[lane].delete();
    has_begun = 0;
    script_ui = 0;
    grid_ui = $urandom_range(WORDS_PER_REPEAT - 1) * WORD_UI;
  endfunction

  function void process(ref lane_levels_s word[WORD_UI],
                        input clock_lane_script script);
    bit [CLOCK_LANES-1:0] shows;
    foreach (word[ui]) begin
      remember(0, word[ui].clock_p);
      remember(1, word[ui].clock_n);
      remember(2, word[ui].track);
    end
    foreach (recent[lane]) shows[lane] = shows_pattern(lane);
    if (shows != 0) has_begun = 1;
    if (script != null) begin
      follow_script(word, script);
      return;
    end
    foreach (word[ui]) begin
      bit level = grid_ui % ITERATION_UI < CLOCK_UI && !grid_ui[0];
      word[ui].clock_p = shows[0] && level;
      word[ui].clock_n = shows[1] && level;
      word[ui].track = shows[2] && level;
      grid_ui++;
    end
  endfunction

  local function void follow_script(ref lane_levels_s word[WORD_UI],
                                    input clock_lane_script script);
    foreach (word[ui]) begin
      word[ui].clock_p = has_begun && script.level_at(0, script_ui);
      word[ui].clock_n = has_begun && script.level_at(1, script_ui);
      word[ui].track = has_begun && script.level_at(2, script_ui);
      if (has_begun) script_ui++;
    end
  endfunction

  local function void remember(int unsigned lane, bit level);
    recent[lane].push_back(level);
    if (recent[lane].size() > ITERATION_UI) void'(recent[lane].pop_front());
  endfunction

  // Iteration may end at any position in the last samples, so the samples
  // are the pattern rotated by some number of UI
  local function bit shows_pattern(int unsigned lane);
    if (recent[lane].size() < ITERATION_UI) return 0;
    for (int unsigned turn = 0; turn < ITERATION_UI; turn++)
      if (matches_turned(lane, turn)) return 1;
    return 0;
  endfunction

  local function bit matches_turned(int unsigned lane, int unsigned turn);
    foreach (recent[lane][ui]) begin
      int unsigned place = (ui + turn) % ITERATION_UI;
      if (recent[lane][ui] != (place < CLOCK_UI && !place[0])) return 0;
    end
    return 1;
  endfunction
endclass
