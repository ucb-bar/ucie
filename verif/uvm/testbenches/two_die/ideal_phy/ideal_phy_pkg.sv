// Settings of the ideal PHY. Each is drawn from the run's seed unless the
// command line sets it, so that a failure can be reproduced with a single
// setting.
package ideal_phy_pkg;
  // UI in a word, and in one group of the Valid framing
  parameter int WORD_UI  = 32;
  parameter int GROUP_UI = 8;

  // Valid is low for the second half of a group
  parameter int VALID_LOW_UI  = 4;
  parameter int VALID_HIGH_UI = GROUP_UI - VALID_LOW_UI;

  // High park holds back the last of the 16 postamble edges
  parameter int USABLE_POSTAMBLE_UI = 15;

  // Word has to be sent within five divided clock edges after it is accepted,
  // as the controller keeps its Lanes on for that long. The sender reserves
  // half a UI for moving its edges in both directions.
  parameter int TX_WORDS_IN_PHY   = 5;
  parameter int MAX_SEND_DELAY_UI = (TX_WORDS_IN_PHY - 1) * WORD_UI - 1;

  // Design's own receiver delivers a word up to three word clocks after its
  // last UI, and it can delay a Lane by two more
  parameter int MAX_LATE_WORDS    = 5;

  // Maximum of the spec, in UI in each direction. The spec allows less skew
  // between the Lanes up to 16 GT/s, which is a UI of 62.5 ps.
  parameter real LANE_SKEW_UI      = 0.12;
  parameter real SLOW_LANE_SKEW_UI = 0.07;
  parameter real SLOW_UI_PS        = 62.0;

  // Jitter of a data Lane relative to the clock
  parameter real DATA_JITTER_UI    = 0.03;

  // Jitter of clock and data together, half of the allowed variation of a
  // single UI
  parameter real SHARED_JITTER_UI = 0.024;
  parameter real DUTY_ERROR_UI    = 0.02;

  // Without a setting a run stays below this percentage of the limits
  parameter int  SMALL_PERCENT     = 20;

  parameter int DATA_LANES = 16;

  // Lanes after the data
  typedef enum int {
    SideLaneValid = DATA_LANES,
    SideLaneTrack,
    SideLaneClkP,
    SideLaneClkN,
    SideLaneCount
  } side_lane_e;

  // The two dies draw separate values, although the same code runs at the same
  // time
  class ideal_settings;
    local int unsigned state;
    local int          low;
    local int          high;
    local rand int     value;

    constraint range_c {value inside {[low:high]};}

    function new(string path);
      state = $urandom;
      foreach (path[i]) state = state * 31 + path[i];
      this.srandom(state);
    endfunction

    // Returns a setting from the command line, or a random one
    function int draw(string name, int low, int high);
      int fixed;
      if ($value$plusargs({name, "=%d"}, fixed)) return fixed;
      this.low  = low;
      this.high = high;

      // Only the object's own randomize uses the seed set above
      if (!this.randomize()) return low;
      return value;
    endfunction
  endclass
endpackage
