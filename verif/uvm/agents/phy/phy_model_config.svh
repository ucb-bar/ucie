// Implementation choices of a PHY, randomized once per run
class phy_model_config extends uvm_object;
  // Receive clock that this die requested from the remote
  bit requests_quarter_rate;

  // Maximum number of words in flight in this PHY, per direction. Both numbers
  // are inputs of the controller, and the whole testbench uses them
  localparam int unsigned WORDS_SENT_MOST = 5;
  localparam int unsigned WORDS_KEPT_MOST = 6;
  int unsigned words_sent_most = WORDS_SENT_MOST;
  int unsigned words_held_most = WORDS_KEPT_MOST;

  // Number of words from the edge that takes a word until its first UI is at
  // the bumps. The PHY has finished the word one edge after the last of these
  rand int unsigned transmit_delay_words;

  // Model counts the UI since the remote last sent Valid high. After this
  // many UI the model delivers each complete sampled group, and each further
  // group immediately, so none remains when the clock stops. Up to
  // 7 UI remain for the next group. None of them may belong to the last frame,
  // so the minimum is the low half of the frame plus those UI. The maximum is
  // the postamble. A clock that parks high withholds the last edge
  localparam int unsigned END_LOW_UI = GROUP_UI / 2 + HALF_RATE_POSTAMBLE - 1;
  localparam int unsigned END_LOW_UI_LEAST = GROUP_UI / 2 + GROUP_UI - 1;
  rand int unsigned end_low_ui;

  // Some PHYs deliver only complete words and have a few more in flight. This
  // many words, including a partial one, may remain in the PHY when the clock
  // stops, and they precede the next pattern. 0 selects the behavior above
  localparam int ANY_WORDS = -1;
  int words_wanted = ANY_WORDS;
  int unsigned words_held;

  // Only in the tests of MBTRAIN. In other states the remote would have to send
  // the clock that such a PHY needs after each burst
  bit keeps_words;

  // PHY detects the end of a burst from the last high UI and drops a last
  // word that contains nothing else. The controller can't detect this, so it
  // doesn't support such a PHY
  bit ends_at_last_high;

  // Time in ns from the enable of a Receiver until its output is valid. The
  // controller requires that this is shorter than a sideband message
  rand int unsigned wake_time;

  // Fraction of a UI from the edge of the local clock to the sampling point
  rand int unsigned local_clock_phase;

  // Delay of the first word clock edge after the control clock, as a percentage
  // of a word
  rand int unsigned transmit_clock_phase;

  // Picoseconds from the request for the local clock until that clock starts,
  // which may be before or after the response. Without a value the clock starts
  // with the next transmit word after the response
  localparam int WITH_TRANSMITTER = -1;
  int local_clock_delay = WITH_TRANSMITTER;

  // Position of the first UI within a word after the divider starts, or
  // ANY_PLACE for a new position at each start
  localparam int ANY_PLACE = -1;
  int start_place = ANY_PLACE;

  // Replaces the clock and Track samples in the clock repair pattern, or null
  // for the received ones
  clock_lane_script clock_script;

  // Replaces the Valid samples in REPAIRVAL, or null for the received ones
  valid_lane_script valid_script;

  // Samples that the PHY still holds when the pattern of REVERSALMB starts, or
  // null for the received ones
  leading_samples front;

  localparam int unsigned PHASE_STEPS = 100;
  localparam int unsigned LONGEST_WAKE_TIME = 80;

  constraint delay_is_legal_c {
    transmit_delay_words < words_sent_most;
  }

  constraint wake_time_is_short_c {
    wake_time <= LONGEST_WAKE_TIME;
  }

  constraint end_is_known_in_time_c {
    end_low_ui dist {[END_LOW_UI_LEAST:END_LOW_UI-1] :/ 2, END_LOW_UI := 1};
  }

  constraint phases_are_legal_c {
    local_clock_phase < PHASE_STEPS;
    transmit_clock_phase < PHASE_STEPS;
  }

  `uvm_object_utils_begin(phy_model_config)
    `uvm_field_int(transmit_delay_words, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(end_low_ui, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(ends_at_last_high, UVM_DEFAULT)
    `uvm_field_int(words_held, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(wake_time, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(local_clock_phase, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(transmit_clock_phase, UVM_DEFAULT | UVM_DEC)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
    void'($value$plusargs("PHY_WORDS=%0d", words_held_most));
    void'($value$plusargs("PHY_WORDS_SENT=%0d", words_sent_most));
  endfunction

  // Derived from the seed only, so that a few consecutive seeds cover all
  // values
  function void draw_words(int unsigned seed);
    int unsigned choices = words_held_most + 1;
    words_held = words_wanted == ANY_WORDS ?
                 (seed + seed / choices) % choices : words_wanted;
    if (ends_at_last_high) words_held = 0;
  endfunction

  function int unsigned ui_held_most();
    return words_held_most * WORD_UI;
  endfunction

  function int unsigned words_held_now();
    return keeps_words ? words_held : 0;
  endfunction
endclass
