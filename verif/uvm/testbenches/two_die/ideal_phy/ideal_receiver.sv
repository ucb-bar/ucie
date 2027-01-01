// Samples every Lane once per clock edge and delivers words of 32 UI, as a PHY
// does that divides the forwarded clock. An incomplete last word of a burst is
// held until the clock runs again. A run may select a PHY that delivers a short
// word early, padded with low UI, which isn't required of any PHY.
`timescale 1ps/100fs
module ideal_receiver
  import ideal_phy_pkg::*;
(
  input logic                bumps  [SideLaneCount],
  input logic                enable [SideLaneCount],
  input logic                own_div_clk,
  input logic                use_own_clk,
  input logic                clk_en,
  input logic                divider_rstb,
  input logic                datapath_rst,
  output logic [WORD_UI-1:0] words  [SideLaneCount],
  output logic               div_clk,
  output logic               datapath_rst_sync
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  localparam int PERCENT = 100;

  // Word settles before its clock edge, and the clock then stays high for a
  // fixed time. The time between samples has no meaning after a gap, so both
  // are fixed times. A short word can follow 8 UI after a full one, which is
  // 250 ps at 32 GT/s, and both times have to fit into this period.
  localparam int MAX_SETUP_PS = 40;
  localparam int MIN_HIGH_PS  = 20;
  localparam int MAX_HIGH_PS  = 200;

  // Longer than a UI at the lowest rate
  localparam realtime LONGEST_UI_TIME = 1ns;

  // No pattern is this long, so a clock that reaches this count after Valid is
  // free running
  localparam int LONGEST_UI = 8400;

  // Remote's clock has stopped once this many UI had no edge
  localparam int REST_UI = 8;

  // Remote's clock runs at least this long after a burst
  localparam int LEAST_POSTAMBLE_UI = 16;

  // Single flop isn't a synchronizer
  localparam int MIN_RST_STAGES = 2;
  localparam int MAX_RST_STAGES = 4;

  // Duration of one sideband message. No pattern starts sooner after a receiver
  // is switched on
  localparam int MAX_SETTLE_NS  = 80;

  // UI sampled since the last word was delivered, oldest first
  logic [2*WORD_UI-1:0] held [SideLaneCount];
  int                   count;

  // Number of UI since the last word was delivered. A short word may leave some
  // of them
  int                   since_word;

  // Number of UI since Valid was last high, in a burst whose last word hasn't
  // been delivered
  int                   since_valid;

  // Number of UI since the remote's clock restarted, and the length of one UI
  int      since_rest;
  realtime ui = LONGEST_UI_TIME;

  // Consecutive high UI of Valid
  int                   valid_run;

  // Burst appears to have ended, so each group is delivered as soon as it
  // is complete
  bit runs_out;
  bit in_burst;
  bit end_noted;

  // Zero by default. A PHY with registers after its Lanes delivers each word
  // this many word clocks late, so the last words stay in it once the clock
  // stops. Only for whole words, and the postamble set by software has to push
  // them out.
  int                   late_words;
  typedef struct {logic [WORD_UI-1:0] lanes [SideLaneCount];} word_t;
  word_t                kept [$];

  // Off by default. The incomplete last word of a burst is delivered once the
  // remote's clock has stopped, and never because of the level of Valid. Bursts
  // that share a word need such a PHY.
  bit                   by_clock;

  // Both off by default. With the first one a short idle time of the clock is
  // counted as a UI, so some bursts are closed and others share a word. The
  // second one closes a word in the middle of a group, which the interface
  // forbids.
  bit                   uneven_rest;
  bit                   part_group;
  realtime              last_gap;
  realtime              steady_ui = LONGEST_UI_TIME;

  // Minimum distance between two edges of the word clock
  int                   least_ui = WORD_UI;

  // Number of UI of a burst in its last word, which determines how long the PHY
  // waits for the rest of it, and the smallest distance between two words
  int          last_ui;
  int          closest = WORD_UI;
  int unsigned bursts;
  int unsigned ends_early;
  covergroup   burst_end_cg;
    option.per_instance = 0;
    last_ui_cp: coverpoint last_ui {bins ui[] = {[1:WORD_UI]};}
    least_ui_cp: coverpoint least_ui {
      bins divider  = {WORD_UI};
      bins at_16_ui = {16};
      bins at_8_ui  = {8};
    }
    last_x_least: cross last_ui_cp, least_ui_cp;
  endgroup
  burst_end_cg ends_cg = new();

  ideal_settings settings;

  // Off by default. Times the word clock from the last sample, which gives an
  // edge without a word after a gap and suppresses the next one. This violates
  // the interface rule, to show the reaction of the controller.
  bit      stray_edge;
  realtime last_sample;
  realtime sample_gap;

  realtime setup_time;
  realtime high_time;
  int      rst_stages = MIN_RST_STAGES;
  bit      pulse_busy;

  // Time from which a receiver that was switched on reads its Lane, and the
  // number of times that it read Valid before that
  realtime     settled_at [SideLaneCount];
  int unsigned noisy_ui;

  int      first_ui;
  int      patience;
  int      least_wait;
  real     own_phase;
  realtime last_own_edge;
  logic    clk_level;

  // N samples as well, as described at the clock edges below
  bit      quarter;

  initial begin
    div_clk   = 1'b0;
    clk_level = 1'b0;
    foreach (words[i]) words[i] = '0;
    settings   = new($sformatf("%m"));
    stray_edge  = $test$plusargs("IDEAL_STRAY_EDGE");
    by_clock    = $test$plusargs("IDEAL_BY_CLOCK");
    uneven_rest = $test$plusargs("IDEAL_UNEVEN_REST");
    part_group  = $test$plusargs("IDEAL_PART_GROUP");
    late_words = 0;
    void'($value$plusargs("IDEAL_LATE_WORDS=%d", late_words));
    if (late_words < 0 || late_words > MAX_LATE_WORDS ||
        late_words > 0 && (by_clock || $test$plusargs("IDEAL_LEAST_UI")))
      `uvm_fatal("ideal_phy", {"words are late by at most the depth of the ",
                 "PHY, and only whole ones"})
    setup_time = settings.draw("IDEAL_SETUP_PS", 1, MAX_SETUP_PS) * 1ps;
    high_time = settings.draw("IDEAL_HIGH_PS", MIN_HIGH_PS, MAX_HIGH_PS) *
                 1ps;
    rst_stages = settings.draw("IDEAL_RST_STAGES", MIN_RST_STAGES,
                               MAX_RST_STAGES);
    `uvm_info("ideal_phy", $sformatf(
      "%m words settle for %0.0f ps, clock high for %0.0f ps, %0d reset stages",
      setup_time / 1ps, high_time / 1ps, rst_stages), UVM_LOW)
    restart();
  end

  // Word grid restarts in each bring-up
  task automatic restart();
    // P ran alone in the test of the clock Lanes
    quarter = 0;
    if (settings == null) return;
    first_ui = settings.draw("IDEAL_FIRST_UI", 0, WORD_UI - 1);
    patience = settings.draw("IDEAL_PATIENCE", 1, USABLE_POSTAMBLE_UI);

    // Lost frame can't be distinguished from 8 UI after the burst. Runs with
    // errors on Valid select a PHY that waits longer than that, so that it
    // doesn't split a burst.
    if ($value$plusargs("IDEAL_LEAST_PATIENCE=%d", least_wait) &&
        patience < least_wait) patience = least_wait;
    own_phase = settings.draw("IDEAL_OWN_PHASE", 0, PERCENT - 1) /
                  real'(PERCENT);
    if (!$value$plusargs("IDEAL_LEAST_UI=%d", least_ui)) least_ui = WORD_UI;
    count       = first_ui;
    since_word  = first_ui;
    since_valid = 0;
    since_rest  = 0;
    valid_run   = 0;
    runs_out    = 0;
    in_burst    = 0;
    end_noted   = 0;
    foreach (held[i]) held[i] = '0;
    kept.delete();
    repeat (late_words) begin
      word_t nothing;
      foreach (nothing.lanes[i]) nothing.lanes[i] = '0;
      kept.push_back(nothing);
    end
    `uvm_info("ideal_phy", $sformatf(
      "%m starts words %0d UI in, %0d UI apart at least%s", first_ui, least_ui,
      least_ui < WORD_UI ? $sformatf(
        ", short ones %0d UI after a burst", patience) : ""), UVM_LOW)
  endtask

  always @(posedge divider_rstb) restart();
  always @(negedge use_own_clk) restart();

  for (genvar i = 0; i < SideLaneCount; i++) begin : g_enable
    always @(posedge enable[i]) if (settings != null)
      settled_at[i] = $realtime +
                      settings.draw("IDEAL_SETTLE_NS", 0, MAX_SETTLE_NS) * 1ns;
  end

  function automatic bit reads(int lane);
    return enable[lane] === 1'b1 && $realtime >= settled_at[lane];
  endfunction

  // Both edges of P sample. At a quarter of the rate N is a second phase, one
  // UI after P, and its edges sample as well. This receiver detects this case
  // by the level of N when P rises, as the controller doesn't report it to the
  // PHY. A transition through an unknown level is one edge.
  localparam realtime LEAST_PHASE = 15ps;
  logic               level_n     = 1'b0;

  // N with a small delay, as the two can switch in either order
  logic    late_n;
  always @(bumps[SideLaneClkN]) late_n <= #(LEAST_PHASE) bumps[SideLaneClkN];
  always @(bumps[SideLaneClkP]) if (bumps[SideLaneClkP] === ~clk_level) begin
    clk_level = bumps[SideLaneClkP];
    if (clk_level) quarter = late_n === 1'b0;
    sample_edge();
  end
  always @(bumps[SideLaneClkN]) if (bumps[SideLaneClkN] === ~level_n) begin
    level_n = bumps[SideLaneClkN];
    if (quarter) sample_edge();
  end

  task automatic sample_edge();
    if (use_own_clk !== 1'b1 && reads(SideLaneClkP)) sample();
  endtask

  // Clock Lane check reads the remote's clock Lanes as data, so it needs a
  // local clock
  always @(posedge own_div_clk) begin
    if (use_own_clk === 1'b1 && last_own_edge > 0)
      sample_word(($realtime - last_own_edge) / WORD_UI);
    last_own_edge = $realtime;
  end

  task automatic sample_word(realtime own_ui);
    fork
      begin
        #(own_phase * own_ui);
        for (int i = 0; i < WORD_UI; i++) begin
          if (use_own_clk === 1'b1) sample();
          if (i < WORD_UI - 1) #(own_ui);
        end
      end
    join_none
  endtask

  task automatic sample();
    if (clk_en !== 1'b1 || divider_rstb !== 1'b1) return;
    sample_gap  = $realtime - last_sample;
    last_sample = $realtime;

    // Undriven Lane can read as any value, and so can a Lane whose receiver
    // is off or not ready yet
    foreach (bumps[i])
      held[i][count] = $isunknown(bumps[i]) || !reads(i) ? $urandom_range(1)
                                                         : bumps[i];
    if (sample_gap > REST_UI * ui) since_rest = 0;
    if (sample_gap < LONGEST_UI_TIME) ui = sample_gap;

    // Two gaps of about the same length are UI. A single one can be an idle
    // time of the clock, which at a high rate is shorter than the longest UI
    if (sample_gap < 2 * last_gap && last_gap < 2 * sample_gap)
      steady_ui = sample_gap;
    last_gap = sample_gap;
    since_rest++;
    noisy_ui += $isunknown(bumps[SideLaneValid]) || !reads(SideLaneValid);
    count++;
    since_word++;
    if (held[SideLaneValid][count-1]) valid_run++;
    else valid_run = 0;
    if (valid_run > 0 && !is_odd_ui()) begin
      since_valid = 0;
      in_burst    = 1;
      end_noted   = 0;
      runs_out    = 0;
    end else begin
      since_valid++;
      if (in_burst && !end_noted && valid_run == 0 &&
          since_valid > VALID_LOW_UI) note_end();
    end

    // First burst may have lost Valid from its start on, and then only the
    // clock shows its presence. Its groups are delivered as well.
    if (!in_burst && use_own_clk !== 1'b1 && since_rest == LEAST_POSTAMBLE_UI)
    begin
      in_burst  = 1;
      runs_out  = 1;
      end_noted = 1;
    end
    if (count == WORD_UI) hand_over(WORD_UI);
    else if (in_burst && use_own_clk !== 1'b1 && valid_run == 0 && !by_clock)
      end_burst();
  endtask

  initial forever begin
    realtime rest;
    wait (by_clock && count >= (part_group || uneven_rest ? 1 : GROUP_UI) &&
          since_rest > 0 && use_own_clk !== 1'b1);
    rest = last_sample + REST_UI * (uneven_rest ? ui : steady_ui) - $realtime;

    // Delay below the time precision would be zero and cause an endless loop.
    // A clock that parks high hasn't yet sent the last UI of the postamble, so
    // only whole groups are delivered and the remaining UI wait for it.
    if (rest >= 100fs) #(rest);
    else if (count < GROUP_UI && !part_group) @(count);
    else hand_over(part_group ? count : count / GROUP_UI * GROUP_UI);
  end

  // Each group has four high UI in a row. A single high UI or a fifth one is an
  // error or the start of the next group, and only the next UI shows which. The
  // last word must not wait longer because of an error, so such a UI alone
  // doesn't count as part of the burst, and no short word ends with it.
  function automatic bit is_odd_ui();
    return in_burst && (valid_run == 1 || valid_run > VALID_HIGH_UI);
  endfunction

  // Current sample is the first one after the burst
  task automatic note_end();
    end_noted = 1;
    if (use_own_clk === 1'b1) return;
    last_ui = count == 1 ? WORD_UI : count - 1;
    bursts++;
    if (last_ui == 1) ends_early++;
    ends_cg.sample();
  endtask

  final $display("[ideal_ends] %s", $sformatf(
    "%m sampled %0d bursts, %0d of them ended 1 UI into a word, words %0d UI %s%0d",
    bursts, ends_early, closest, "apart at least, UI of noise on Valid ",
    noisy_ui));

  // Once Valid has been low for long enough, the complete groups are delivered,
  // and from then on each further group when it completes. No group therefore
  // remains when the clock stops, whatever errors Valid had, and even if it was
  // lost up to the end of the burst.
  task automatic end_burst();
    int postamble = since_valid - VALID_LOW_UI;
    int whole     = count / GROUP_UI * GROUP_UI;
    if (since_word < least_ui) return;
    if (runs_out) begin
      if (since_valid > LONGEST_UI) in_burst = 0;
      if (count == whole) hand_over(whole);
    end else if (postamble >= patience && whole >= count - postamble) begin
      runs_out = 1;
      if (whole > 0) hand_over(whole);
    end
  endtask

  task automatic hand_over(int num_ui);
    word_t next;
    if (num_ui % GROUP_UI != 0)
      `uvm_error("model_fill", $sformatf(
        "%m expected whole groups of %0d UI in a word, actual %0d UI",
        GROUP_UI, num_ui))
    foreach (words[i]) begin
      next.lanes[i] = held[i][WORD_UI-1:0] & ~('1 << num_ui);
      held[i]       = held[i] >> num_ui;
    end
    kept.push_back(next);
    next = kept.pop_front();
    foreach (words[i]) words[i] = next.lanes[i];
    if (since_word < closest) closest = since_word;
    count     -= num_ui;
    since_word = 0;
    `uvm_info("ideal_rx", $sformatf(
      "%m %0d UI, Valid 0x%0h, clock 0x%0h, Lane 0 0x%0h, Lane 1 0x%0h", num_ui,
      words[SideLaneValid], words[SideLaneClkP], words[0], words[1]), UVM_HIGH)
    pulse();
  endtask

  always @(posedge div_clk)
    `uvm_info("ideal_edge", $sformatf("%m Valid 0x%0h", words[SideLaneValid]),
              UVM_HIGH)

  // Word settles before the edge that samples it. Two overlapping pulses
  // would lose a word, which is an error of this model and not of the
  // controller.
  task automatic pulse();
    realtime setup = stray_edge ? sample_gap / 4 : setup_time;
    realtime high  = stray_edge ? sample_gap * GROUP_UI : high_time;
    if (pulse_busy && !stray_edge)
      `uvm_error("ideal_pulse_case", $sformatf(
        "%m expected the word clock low before the next word"))
    pulse_busy = 1;
    fork
      begin
        #(setup) div_clk = 1'b1;
        #(high) div_clk = 1'b0;
        pulse_busy = 0;
      end
    join_none
  endtask

  logic [MAX_RST_STAGES-1:0] rst_pipe = '1;
  always @(posedge div_clk or posedge datapath_rst)
    if (datapath_rst) rst_pipe <= '1;
    else rst_pipe <= rst_pipe << 1;
  assign datapath_rst_sync = rst_pipe[rst_stages-1];
endmodule
