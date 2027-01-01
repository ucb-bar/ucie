// Samples of Valid that replace the remote's pattern in REPAIRVAL. Valid isn't
// driven before the pattern, so noise precedes some consecutive whole
// iterations and a wrong iteration directly after them. The first UI of the
// iterations is at any position of a word
class valid_lane_script extends uvm_object;
  typedef enum int {LeadingNoiseRandom, LeadingNoiseHigh, LeadingNoiseLow,
      LeadingNoiseFalseStart} leading_noise_e;

  localparam int unsigned ITERATION_UI = GROUP_UI;
  localparam bit [ITERATION_UI-1:0] ITERATION = 'h0F;

  // Remote sends 1024 UI, and the last words may not reach the design
  localparam int unsigned NOISE_UI_MOST = 512;

  // Longest run of good iterations in the noise, which is too short to be
  // detected
  localparam int unsigned FALSE_ITERATIONS_MOST = 12;

  leading_noise_e      noise;
  int unsigned noise_ui;
  int unsigned good_iterations;

  // Set while the script runs. Only then does the next rise of Valid start it
  bit is_running;
  bit is_followed;

  // Position within a word at which the good iterations began
  int unsigned place;
  bit          has_begun;

  local bit                    levels[$];
  local bit [ITERATION_UI-1:0] last_noise;

  `uvm_object_utils(valid_lane_script)

  function new(string name = "");
    super.new(name);
  endfunction

  function void draw(int unsigned good_iterations);
    int unsigned shift = $urandom_range(ITERATION_UI - 1, 1);
    this.good_iterations = good_iterations;
    noise = leading_noise_e'($urandom_range(LeadingNoiseFalseStart));
    noise_ui = $urandom_range(3) == 0 ? $urandom_range(2 * ITERATION_UI) :
                                        $urandom_range(NOISE_UI_MOST);

    // Samples before a short pattern are undefined and could supply the
    // missing iteration
    if (good_iterations == pattern_judge::ITERATIONS_TO_DETECT - 1 &&
        noise_ui < ITERATION_UI) noise_ui += ITERATION_UI;
    `uvm_info("lane_script", convert2string(), UVM_LOW)
    for (int unsigned ui = 0; ui < noise_ui; ui++)
      levels.push_back(noise_at(ui, shift));
    end_noise();
    repeat (good_iterations) add_iteration(ITERATION);
  endfunction

  local function bit noise_at(int unsigned ui, int unsigned shift);
    case (noise)
      LeadingNoiseHigh: return 1;
      LeadingNoiseLow:  return 0;
      LeadingNoiseFalseStart:
        return ITERATION[(ui + noise_ui * ITERATION_UI - noise_ui + shift) %
                         ITERATION_UI] ^
               (ui % (FALSE_ITERATIONS_MOST * ITERATION_UI) == 0);
      default:    return $urandom_range(1);
    endcase
  endfunction

  // Last UI of the noise could look like one more iteration
  local function void end_noise();
    int unsigned first = noise_ui - ITERATION_UI;
    if (noise_ui < ITERATION_UI) return;
    foreach (last_noise[ui]) last_noise[ui] = levels[first + ui];
    if (last_noise != ITERATION) return;
    first += $urandom_range(ITERATION_UI - 1);
    levels[first] = !levels[first];
  endfunction

  local function void add_iteration(bit [ITERATION_UI-1:0] iteration);
    for (int unsigned ui = 0; ui < ITERATION_UI; ui++)
      levels.push_back(iteration[ui]);
  endfunction

  function void start();
    is_followed |= is_running;
  endfunction

  // Each iteration after the good ones has one wrong UI
  function bit next_level(int unsigned place_in_word);
    if (levels.size() == 0)
      add_iteration(ITERATION ^ (1 << $urandom_range(ITERATION_UI - 1)));
    if (!has_begun && levels.size() == good_iterations * ITERATION_UI) begin
      has_begun = 1;
      place = place_in_word;
    end
    return levels.pop_front();
  endfunction

  function bit is_detected();
    return good_iterations >= pattern_judge::ITERATIONS_TO_DETECT;
  endfunction

  virtual function string convert2string();
    return $sformatf("%0d UI of noise, %s, then %0d iterations",
                     noise_ui, noise.name(), good_iterations);
  endfunction
endclass
