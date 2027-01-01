// Detects the clock repair pattern on one Lane. The detector needs no clock,
// and the spec doesn't define the first level of the pattern on TCKN
class repair_pattern_detector extends uvm_object;
  localparam int unsigned ITERATION_UI = training_pattern::REPAIR_ITERATION_UI;
  localparam int unsigned CLOCK_UI = training_pattern::REPAIR_CLOCK_UI;
  localparam int unsigned ITERATIONS_TO_DETECT = 16;

  // Oldest UI is the highest bit. A pattern that starts high matches one
  // that starts low one UI before its end, so each has a separate counter
  localparam int unsigned STARTS = 2;
  localparam bit [STARTS-1:0][ITERATION_UI-1:0] PATTERNS = {
    {{CLOCK_UI / 2{2'b10}}, {ITERATION_UI - CLOCK_UI{1'b0}}},
    {{CLOCK_UI / 2{2'b01}}, {ITERATION_UI - CLOCK_UI{1'b0}}}
  };

  int unsigned longest_run;

  string lane;

  local bit [ITERATION_UI-1:0] recent;
  local int unsigned since_match[STARTS];
  local int unsigned run[STARTS];

  `uvm_object_utils(repair_pattern_detector)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    recent = '0;
    longest_run = 0;
    foreach (run[start]) begin
      since_match[start] = 0;
      run[start] = 0;
    end
  endfunction

  function void take(bit level);
    recent = {recent[ITERATION_UI-2:0], level};
    foreach (run[start]) begin
      since_match[start]++;
      if (recent != PATTERNS[start]) continue;
      run[start] = since_match[start] == ITERATION_UI ? run[start] + 1 : 1;
      since_match[start] = 0;
      if (run[start] > longest_run) longest_run = run[start];
    end
  endfunction

  function bit is_detected();
    return longest_run >= ITERATIONS_TO_DETECT;
  endfunction
endclass
