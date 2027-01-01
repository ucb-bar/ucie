// Number of good iterations of the Lane ID on each Lane, and the first good
// one. All others of the 128 iterations have at least one error, while Valid
// frames the whole pattern correctly
class lane_id_script extends uvm_object;
  localparam int unsigned ITERATIONS = 128;
  localparam int unsigned ITERATION_UI = pattern_settings::LANE_ID_BITS;
  localparam int unsigned ENOUGH = pattern_judge::ITERATIONS_TO_DETECT;

  int unsigned first_good[DATA_LANES];
  int unsigned good[DATA_LANES];

  local bit [ITERATION_UI-1:0] wrong_ui[DATA_LANES][ITERATIONS];

  `uvm_object_utils(lane_id_script)

  function new(string name = "");
    super.new(name);
    foreach (good[lane]) good[lane] = ITERATIONS;
    foreach (wrong_ui[lane, i])
      while (wrong_ui[lane][i] == 0)
        wrong_ui[lane][i] = $urandom_range(1) ?
            ITERATION_UI'(1) << $urandom_range(ITERATION_UI - 1) :
            ITERATION_UI'($urandom());
  endfunction

  function void set_lane(int unsigned lane, int unsigned first,
                         int unsigned count);
    first_good[lane] = first;
    good[lane] = count;
  endfunction

  function bit is_wrong(int unsigned lane, int unsigned place);
    int unsigned iteration = place / ITERATION_UI;
    if (iteration >= first_good[lane] &&
        iteration < first_good[lane] + good[lane]) return 0;
    return wrong_ui[lane][iteration][place % ITERATION_UI];
  endfunction

  function lane_set_t failing_lanes();
    foreach (good[lane]) failing_lanes[lane] = good[lane] < ENOUGH;
  endfunction

  // Lanes with enough good iterations that no longer have enough once the first
  // iterations of the pattern and those that reach into its last UI are
  // excluded
  function lane_set_t ambiguous_lanes(int unsigned uncounted,
                                     int unsigned last_ui);
    int unsigned last = (ITERATIONS * ITERATION_UI - last_ui) / ITERATION_UI;
    ambiguous_lanes = '0;
    foreach (good[lane]) begin
      int unsigned from = first_good[lane];
      int unsigned behind = from + good[lane];
      if (from < uncounted) from = uncounted;
      if (behind > last) behind = last;
      ambiguous_lanes[lane] = good[lane] >= ENOUGH && behind < from + ENOUGH;
    end
  endfunction
endclass
