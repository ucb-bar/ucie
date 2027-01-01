// Detects the UI that a receiver loses when the clock restarts after an idle
// time. The interface samples Valid at the pins at each clock edge, with the
// delay of the PHY's samplers, and compares the result with the words from the
// PHY. The count of lost UI is valid only for a test in which every word
// matches, so a word with too many or too few UI ends the excuse. Bound into
// each die.
//
// Delay belongs to the model of the design's PHY. With another PHY the
// words don't match and nothing is excused.
`timescale 1ps/100fs
interface first_ui_if #(parameter int WORD_UI = 32) (
  input logic clk_p,
  input logic valid,
  input logic div_clk,
  input logic [WORD_UI-1:0] word
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Delay from the pins to the samplers of the PHY model
  localparam realtime CLOCK_LATE = 89ps;

  // Clock counts as idle once this many UI had no edge
  localparam int REST_UI  = 5;
  localparam int GROUP_UI = 8;
  localparam int HIGH_UI  = 4;

  // If the first word arrives more than this many UI after a rise of Valid, the
  // burst began with another rise
  localparam int      LATEST_UI  = 2 * GROUP_UI;

  // Value before the first measurement
  localparam real     FAR_PS     = 1.0e9;

  // More UI than the PHY and its Lane delays can hold
  localparam int KEPT_UI   = 1024;
  localparam int MOST_HELD = 8 * WORD_UI;

  // Sampled UI of Valid, the newest one last
  bit          kept [$];

  // Number of UI already removed from the front of the queue
  longint      gone;

  // Possible positions of the last word among all UI. A repeating pattern
  // matches at many positions, and the following words exclude all but one.
  longint      places [$];

  // Counts of the current test
  int unsigned rests;
  int unsigned lost;
  int unsigned most_lost;
  int unsigned first_lost;
  int unsigned words;
  int unsigned misfits;

  // Samples so close to a change of Valid that the PHY model decides at random,
  // the nearest changes on both sides of a sample, and the model's limits for
  // them. Only the model of the design's PHY is monitored for this.
  int unsigned on_edge;
  real         nearest_before = FAR_PS;
  real         nearest_behind = FAR_PS;
  real         setup_ps;
  real         hold_ps;

  // For an injected fault, inverts the decisions that are closer to a change
  // than this
  real         spoil_ps;
  int unsigned spoiled;

  // Counts of the whole run, with the bursts sorted by the number of UI they
  // lost
  int unsigned by_loss [HIGH_UI+1];
  int unsigned all_rests;
  int unsigned last_lost;
  int unsigned all_words;
  int unsigned all_misfits;

  realtime last_edge;
  realtime last_gap;
  realtime ui = 250ps;

  // Valid as the remote sent it, without the errors injected by a test, the
  // time of its rise at the pins, and whether the clock was idle before
  logic    sent_valid;
  bit      of_die_a;
  realtime valid_rise;
  bit      has_risen;
  bit      rested;

  initial of_die_a = uvm_is_match("*dut_a*", $sformatf("%m"));
  assign sent_valid = of_die_a ? tb.b_link.sent_valid
                               : tb.a_link.sent_valid;

  // Start of the burst, even if no sample falls into its first high UI. A
  // rise without a following sample was caused by a Lane that was turned on or
  // off.
  always @(posedge sent_valid)
    if ((!has_risen || $realtime - valid_rise > LATEST_UI * ui) &&
        (rested || $realtime - last_edge > REST_UI * ui)) begin
      valid_rise = $realtime;
      has_risen  = 1;
    end

  always @(clk_p) if (!$isunknown(clk_p)) begin
    automatic realtime gap = $realtime - last_edge;

    // Two periods of about the same length are UI. A single one can be an idle
    // time or a glitch from before the training
    if (gap < 2 * last_gap && last_gap < 2 * gap) ui = gap;
    else if (gap > REST_UI * ui) rested = 1;
    last_gap  = gap;
    last_edge = $realtime;
    fork
      #(CLOCK_LATE) sample();
    join_none
  end

  function automatic void note_change(
    bit is_behind, real distance_ps, real setup, real hold
  );
    setup_ps = setup;
    hold_ps  = hold;
    if (distance_ps < (is_behind ? hold : setup)) on_edge++;
    if (is_behind && distance_ps < nearest_behind) nearest_behind = distance_ps;
    if (!is_behind && distance_ps < nearest_before)
      nearest_before = distance_ps;
  endfunction

  function automatic string describe_edge();
    if (hold_ps == 0.0) return "no edge of Valid measured";
    return $sformatf(
      {"Valid changed %0.1f ps before and %0.1f ps after a sample, within ",
       "%0.1f and %0.1f it is on an edge"}, nearest_before, nearest_behind,
      setup_ps, hold_ps);
  endfunction

  // First sample of a burst after an idle time gives its position in the
  // burst
  function automatic void sample();
    kept.push_back(valid === 1'b1);
    if (kept.size() > KEPT_UI) begin
      void'(kept.pop_front());
      gone++;
    end
    if (has_risen && $realtime - valid_rise > LATEST_UI * ui) has_risen = 0;
    if (rested && has_risen) begin
      int late = int'($floor(($realtime - valid_rise) / ui));
      if (rests == 0) first_lost = late;
      if (late > most_lost) most_lost = late;
      by_loss[late > HIGH_UI ? HIGH_UI : late]++;
      if (late > 0)
        `uvm_info("first_ui_at", $sformatf(
          "%m lost %0d UI, Valid rose %0.1f ps before the first sample",
          late, ($realtime - valid_rise) / 1ps), UVM_LOW)
      rests++;
      lost  += late;
      all_rests++;
      last_lost = late;
      rested    = 0;
      has_risen = 0;
    end
  endfunction

  function automatic bit fits(longint position);
    if (position < gone || position + WORD_UI > gone + kept.size()) return 0;
    for (int i = 0; i < WORD_UI; i++)
      if (word[i] !== kept[int'(position - gone) + i]) return 0;
    return 1;
  endfunction

  // Each word directly follows the previous one, unless the PHY added or
  // dropped UI
  always @(posedge div_clk) begin
    automatic longint still [$];
    foreach (places[i])
      if (fits(places[i] + WORD_UI)) still.push_back(places[i] + WORD_UI);
    if (still.size() > 0) begin
      words++;
      all_words++;
    end else begin
      automatic longint newest = gone + kept.size() - WORD_UI;
      if (places.size() > 0) begin
        misfits++;
        all_misfits++;
      end

      // Idle word matches everywhere and determines no position
      if (word !== '0)
        for (longint position = newest; position > newest - MOST_HELD; position--)
          if (fits(position)) still.push_back(position);
    end
    places = still;
  end

  function automatic void clear();
    rests          = 0;
    lost           = 0;
    most_lost      = 0;
    first_lost     = 0;
    words          = 0;
    misfits        = 0;
    on_edge        = 0;
    has_risen      = 0;
    nearest_before = FAR_PS;
    nearest_behind = FAR_PS;
  endfunction

  final $display("[first_ui_loss] %s", $sformatf(
    {"%m bursts after an idle time of the clock by the UI they lost, 0 to %0d or ",
     "more, %p, %0d words in a row, %0d that didn't fit"}, HIGH_UI, by_loss,
    all_words, all_misfits));
endinterface

bind UcieTL first_ui_if u_first_ui (
  .clk_p   (phy.io_top_rxClkP),
  .valid   (phy.io_top_rxValid),
  .div_clk (phy.io_clkRst_rxDivClk),
  .word    (phy.io_rx_valid)
);
