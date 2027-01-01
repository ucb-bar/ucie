// Checks the mainband path of the Adapter with its gates and its clocks.
// flit_tx and flit_rx check the bytes and the verdicts. This module checks when
// a beat passes, where the gates cut, and the state after a clock has stopped.

module adapter_mainband_fv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic tx_clk,
  input logic rx_clk,
  input logic rst,
  input logic dom_rst,
  input logic tx_rst,
  input logic rx_rst,

  // Inputs from the Adapter on `clk`, as `_in` before the input flops and
  // without it behind them
  input format_t format_in,
  input logic tx_gate_in,
  input logic tx_sink_in,
  input logic rx_wanted_in,
  input format_t format,
  input logic tx_gate,
  input logic tx_sink,
  input logic rx_wanted,
  input logic ready,
  input logic tx_shut,
  input logic rx_shut,
  input logic flit_error,
  input logic fdi_irdy,
  input logic fdi_valid,
  input logic [8*N_BYTES-1:0] fdi_data,
  input logic fdi_trdy,
  input logic rdi_irdy,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_trdy,
  input logic rdi_rx_valid,
  input logic [8*N_BYTES-1:0] rdi_rx_data,
  input logic rdi_rx_error,
  input logic fdi_rx_valid,
  input logic [8*N_BYTES-1:0] fdi_rx_data,
  input logic fdi_rx_error,
  input logic flit_cancel,
  input logic flit_end,
  input logic flit_drop,

  // Flit record for the transmit side, and the last good sequence number
  input logic record_in,
  input logic [7:0] rx_good,

  // Internal, on the edge of the word itself. With Retry a lost framing is no
  // error, but no flit counts until the Link has been in Retrain.
  input logic path_error,
  input logic path_lost_place,

  // Internal reset that clears all state of a flit
  input logic rx_clear,

  // Clock watch has seen no sign of the receive clock for three times
  // serRatio
  input logic rx_at_rest,

  // Internal, high while a flit is still open with the gate known to be shut
  input logic rx_goes_on,

  // Gate as seen on the receive clock
  input logic rx_open,

  // RDI is Active, and the Link has ended so that a flit may be cut
  input logic rdi_active,
  input logic may_cut,

  // Time limit for the rest of a flit, where 0 is no limit
  input logic [23:0] timeout,
  input logic lost_word,

  // Sink command has arrived on the transmit clock
  input logic tx_sink_acts,
  input logic sink_shut,
  input logic sink_settled,

  // Both ends of the crossing for flit errors, used with separate clocks
  input logic crossing_error,
  input logic crossing_rearm,
  input logic crossing_report,

  // Control inputs of Retry. `path_own_beat` marks an offered beat that is a
  // replay or a NOP of the Adapter. It belongs to the path for 256B flits, as
  // `path_error` and `path_lost_place` do.
  input logic retry_on_in,
  input logic clear_in,
  input logic retry_on,

  // Retry engine, on the transmit clock
  input logic engine_on,
  input logic engine_gives_up,
  input logic clear,
  input logic [7:0] settings_in_flitTime,
  input logic payload_open,
  input logic path_own_beat,

  // Parity beat is offered
  input logic parity_goes
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (dom_rst);

  /////////////////
  // Environment //
  /////////////////
  // The rules apply to the next values of the input flops, as another clock may
  // sample a new value before `clk` has an edge to check it
  assume_adapter_mainband_only_built_format_selected: assume property (
      is_format_built(format_in, FORMATS)
  );

  // Link manager opens a gate only once the format is in use, and changes
  // the format only between two Links
  wire gates_wanted = tx_gate || tx_sink || rx_wanted;
  wire gates_next = tx_gate_in || tx_sink_in || rx_wanted_in;

  assume_adapter_mainband_gates_open_only_when_ready: assume property (
      !gates_wanted && gates_next |-> ready
  );

  assume_adapter_mainband_format_stable_while_open: assume property (
      gates_next |-> format_in == format
  );

  assume_adapter_mainband_retry_stable_while_open: assume property (
      gates_next |-> retry_on_in == retry_on
  );

  assume_adapter_mainband_retry_only_with_flit_format: assume property (
      retry_on_in |-> format_in != '0
  );

  assume_adapter_mainband_flit_time_not_zero: assume property (
    settings_in_flitTime != 0);

  // Sequence numbers restart with every gate shut, and no gate opens in the
  // same cycle. In Raw Format the sink may open, as no word has a number.
  wire flits_next = tx_gate_in || rx_wanted_in || format_in != '0 && tx_sink_in;

  assume_adapter_mainband_gates_shut_during_number_reset: assume property (
      clear_in |-> !flits_next && !tx_gate && !rx_wanted && tx_shut && rx_shut
  );

  assume_adapter_mainband_no_flits_in_cycle_after_number_reset: assume property (
    clear |-> !flits_next);

  // Format and Retry setting of the last opening apply until the gates are
  // shut
  format_t used, used_q;
  logic retry_used, retry_used_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) {used_q, retry_used_q} <= '0;
    else {used_q, retry_used_q} <= {used, retry_used};
  end
  assign {used, retry_used} =
    gates_wanted ? {format, retry_on} : {used_q, retry_used_q};
  wire raw = used == '0;

  // 68B flit is one beat on FDI and has any position in a stream on RDI.
  // flit_68b_tx and flit_68b_rx check its bytes.
  localparam bit HAS_68B = FORMATS[FLIT_68B];
  wire is_68b = HAS_68B && used[FLIT_68B];

  // Most beats that are sent after the gate shuts. For a stream these are one
  // flit, its end, the header of the pause and five beats of zeros.
  localparam int TX_REST = HAS_68B && BEATS < 8 ? 8 : BEATS;
  logic in_stream, stream_word, own_beat, rx_flit_error, rx_lost_place;

  // Words so far end within a flit
  logic stream_open;
  if (HAS_68B) begin : g_68b
    assign in_stream = AdapterMainbandView.dut.flit68Tx.inStream;
    assign stream_word = AdapterMainbandView.dut.rx68.io_on &&
      AdapterMainbandView.dut.rx68.io_open &&
      AdapterMainbandView.dut.rx68.io_rdi_valid;
    assign stream_open = AdapterMainbandView.dut.rx68.began &&
      !(AdapterMainbandView.dut.rx68.beganHeader[4] &&
        AdapterMainbandView.dut.rx68.beganHeader[15]) &&
      !AdapterMainbandView.dut.rx68.failed;
    assign own_beat = is_68b ?
      !AdapterMainbandView.dut.flit68Tx.io_retry_kind_payload : path_own_beat;
    assign rx_flit_error = is_68b ?
      AdapterMainbandView.dut.rx68.io_flitError : path_error;
    assign rx_lost_place = is_68b ?
      AdapterMainbandView.dut.rx68.io_retry_lostPlace : path_lost_place;
  end else begin : g_only_256b
    assign {in_stream, stream_word, stream_open} = '0;
    assign own_beat = path_own_beat;
    assign rx_flit_error = path_error;
    assign rx_lost_place = path_lost_place;
  end

  // Format or the use of Retry changes only with a new Link, and the
  // sequence numbers restart before that
  logic fresh;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) fresh <= 1'b1;
    else fresh <= clear || fresh && !gates_wanted;
  end

  assume_adapter_mainband_format_change_needs_number_reset: assume property (
      gates_next && !gates_wanted && !fresh |->
      {format, retry_on} == {used_q, retry_used_q}
  );

  // Receiver is requested again only after it was shut
  assume_adapter_mainband_rx_opens_only_when_shut: assume property (
      !rx_wanted && rx_wanted_in |-> rx_shut
  );

  // RDI is Active only after training, which gives the receive clock enough
  // edges to end its reset
  if (SEPARATE) begin : g_reset_over
    assume_adapter_mainband_rx_reset_released_before_active: assume property (
      rx_wanted_in |-> !rx_rst);
  end

  assume_adapter_mainband_sink_and_gate_mutually_exclusive: assume property (
    !(tx_gate_in && tx_sink_in));

  // Link that has ended doesn't return before its flit has ended
  assume_adapter_mainband_sink_held_until_tx_shut: assume property (
      !raw && tx_sink && !tx_shut |-> tx_sink_in
  );

  ///////////////////
  // Transmit path //
  ///////////////////
  wire fdi_offer = fdi_irdy && fdi_valid;
  wire fdi_beat = fdi_offer && fdi_trdy;
  wire rdi_offer = rdi_irdy && rdi_valid;
  wire rdi_beat = rdi_offer && rdi_trdy;

  // Sink may act from its request until its gate has released it
  logic sink_lately;
  crossing_round_model u_sink (
    .from_clk(clk), .from_rst(dom_rst), .now(tx_sink), .to_clk(tx_clk),
    .to_rst(tx_rst), .recently_high(sink_lately));

  logic [BEAT_W-1:0] tx_place;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_place <= '0;
    else if (fdi_beat && !raw && !is_68b) begin
      tx_place <= int'(tx_place) == BEATS - 1 ? '0 : tx_place + 1'b1;
    end
  end
  wire tx_in_flit = tx_place != 0;

  // Position within the replays and NOPs of the Adapter, which don't appear on
  // FDI
  logic [BEAT_W-1:0] own_place;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) own_place <= '0;
    else if (rdi_beat && own_beat && !is_68b) begin
      own_place <= int'(own_place) == BEATS - 1 ? '0 : own_place + 1'b1;
    end

    // Flit has no gap, so this one was dropped with its Link
    else if (!rdi_offer) own_place <= '0;
  end

  // Gate was reported as shut on a control clock edge and hasn't been
  // requested since
  logic tx_closed, tx_closed_q;
  assign tx_closed = !tx_gate && (tx_shut || tx_closed_q);
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) tx_closed_q <= 1'b1;
    else tx_closed_q <= tx_closed;
  end

  // Models the Protocol Layer on FDI as in flit_tx. The status leaves Active
  // only after the gate has shut, so the Protocol Layer has no reason to drop a
  // flit.
  logic offer_owed;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) offer_owed <= 1'b0;
    else offer_owed <= rdi_offer && !own_beat && !rdi_trdy;
  end

  assume_adapter_mainband_fdi_offer_stable_until_accepted: assume property (
    @(posedge tx_clk)
    disable iff (tx_rst) offer_owed |-> fdi_offer || tx_closed);
  if (BEATS > 1) begin : g_flit_beats
    assume_adapter_mainband_fdi_offers_flit_without_gap: assume property (
      @(posedge tx_clk)
      disable iff (tx_rst) tx_in_flit |-> fdi_offer);
  end

  assert_adapter_mainband_fdi_beat_equals_rdi_payload_beat: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) !sink_lately |->
    fdi_beat == (rdi_beat && !own_beat));

  assert_adapter_mainband_tx_same_cycle: assert property (@(posedge tx_clk)
    disable iff (tx_rst) rdi_offer && !own_beat |-> fdi_offer);

  // Only Retry sends beats of its own, and never inside a flit from FDI. With
  // 68B flits the pause and the bytes carried over from one beat to the next
  // also count as own beats.
  assert_adapter_mainband_adapter_beats_only_between_flits: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) rdi_offer && own_beat |->
    !raw && (retry_used || is_68b) && !tx_in_flit);
  if (BEATS > 1) begin : g_several_beats
    assert_adapter_mainband_adapter_flits_have_all_beats: assert property (
      @(posedge tx_clk)
      disable iff (tx_rst) own_place != 0 && !sink_lately |->
      rdi_offer && own_beat);
  end

  assert_adapter_mainband_no_rdi_output_while_tx_shut: assert property (
    @(posedge tx_clk) disable iff (tx_rst)
    tx_closed |-> !rdi_irdy && !rdi_valid);

  // `lp_stallack` rises after the gate has shut, so the gate may not cut a flit
  assert_adapter_mainband_tx_shut_between_flits: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) tx_closed && !raw |->
    !tx_in_flit && (own_place == 0 || sink_lately));

  // Remote would wait for the rest of a stream
  assert_adapter_mainband_tx_shut_only_outside_stream: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) tx_closed |-> !in_stream);

  // FDI status leaves Active after this
  assert_adapter_mainband_no_trdy_while_tx_shut: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) tx_closed && !sink_lately |-> !fdi_trdy);

  assert_adapter_mainband_tx_shut_held_until_gate_opens: assert property (
      tx_shut && !tx_gate |=> tx_shut || tx_gate
  );

  assert_adapter_mainband_sink_shut_held_until_sink: assert property (
      sink_shut && !tx_sink |=> sink_shut || tx_sink
  );

  // With one clock there is no crossing to wait for
  if (!SEPARATE) begin : g_sink_at_once
    assert_adapter_mainband_sink_always_settled_with_one_clock: assert property (
      sink_settled);
  end

  //////////////////
  // Receive path //
  //////////////////
  logic rx_closed, rx_closed_q;
  assign rx_closed = !rx_wanted && (rx_shut || rx_closed_q);
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rx_closed_q <= 1'b1;
    else rx_closed_q <= rx_closed;
  end

  // Gate is surely open, also for the first word after the clock was
  // stopped, whose edge is the first one
  logic rx_open_sure;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rx_open_sure <= 1'b0;
    else rx_open_sure <= rx_wanted;
  end

  // After an error no word is accepted until the Link was down. flit_rx checks
  // which flits are errors.
  //
  // Flit whose rest never arrives is completed with filler beats of the
  // Adapter. With Retry this is no error, and the first filler beat shows it.
  logic rx_lost, rx_gives_up;
  wire rx_begins = rx_rst || rx_closed;

  // Released one clock later, so that the count is still valid as the gate
  // shuts, even if the gate is requested again in the next clock. With one
  // clock the gate opens in that same clock.
  wire rx_starts = rx_rst || rx_closed_q && (SEPARATE != 0 || !rx_wanted);
  always_ff @(posedge rx_clk or posedge rx_begins) begin
    if (rx_begins) rx_lost <= 1'b0;
    else if (rx_flit_error || rx_lost_place || rx_gives_up) rx_lost <= 1'b1;
  end

  assert_adapter_mainband_rx_same_cycle: assert property (@(posedge rx_clk)
    disable iff (rx_rst)
    rx_open_sure && rx_wanted && rdi_rx_valid && !rx_lost && !is_68b |->
    fdi_rx_valid && fdi_rx_data == rdi_rx_data);

  // Every word of a stream reaches the receiver, which has no flop before FDI
  if (HAS_68B) begin : g_stream
    assert_adapter_mainband_rx_stream_word: assert property (@(posedge rx_clk)
      disable iff (rx_rst)
      rx_open_sure && rx_wanted && rdi_rx_valid && is_68b |-> stream_word);

    assert_adapter_mainband_rx_stream_same_cycle: assert property (
      @(posedge rx_clk)
      disable iff (rx_rst) is_68b && fdi_rx_valid |-> rdi_rx_valid);
  end

  // Flit that has started continues after the gate shuts
  if (BEATS > 1) begin : g_rest
    assert_adapter_mainband_started_flit_received_behind_gate: assert property (
      @(posedge rx_clk)
      disable iff (rx_rst) rdi_rx_valid && rx_place != 0 && !rx_lost |->
      fdi_rx_valid && fdi_rx_data == rdi_rx_data);
  end

  assert_adapter_mainband_rx_raw_same_cycle: assert property (@(posedge rx_clk)
    disable iff (rx_rst)
    raw && fdi_rx_valid |-> rdi_rx_valid && fdi_rx_data == rdi_rx_data);

  assert_adapter_mainband_no_fdi_output_while_rx_shut: assert property (
    @(posedge rx_clk) disable iff (rx_rst)
    rx_closed |-> !fdi_rx_valid && !fdi_rx_error);

  // Adapter relies on both gates being shut from its reset on
  assert_adapter_mainband_gates_shut_in_reset: assert property (
    @(posedge clk) disable iff (0)
    $past(dom_rst) |-> tx_shut && rx_shut && sink_shut);

  assert_adapter_mainband_rx_shut_held_until_opened: assert property (
      rx_shut && !rx_wanted |=> rx_shut || rx_wanted
  );

  // Each opening starts with a new flit, whatever the last one left. The last
  // beat shows whether FDI received the end of a flit.
  logic [BEAT_W-1:0] rx_place, rx_place_q;
  always_ff @(posedge rx_clk or posedge rx_begins) begin
    if (rx_begins) rx_place <= '0;
    else if (fdi_rx_valid && !raw && !is_68b) begin
      rx_place <= int'(rx_place) == BEATS - 1 ? '0 : rx_place + 1'b1;
    end
  end
  wire rx_ends = is_68b || int'(rx_place) == BEATS - 1 ||
    halves_alone(used) && (int'(rx_place) + 1) * N_BYTES == HALF_BYTES;

  // Position before the gate was reported as shut
  always_ff @(posedge rx_clk or posedge rx_starts) begin
    if (rx_starts) rx_place_q <= '0;
    else if (fdi_rx_valid && !raw && !is_68b) begin
      rx_place_q <= int'(rx_place_q) == BEATS - 1 ? '0 : rx_place_q + 1'b1;
    end
  end

  assert_adapter_mainband_flit_end_at_last_beat: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) flit_end == (fdi_rx_valid && !raw && rx_ends));

  // Verdict follows with the next edge, even if the gate has shut since.
  // Only the very first edge has no verdict before it.
  assert_adapter_mainband_bad_flit_canceled_next_cycle: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) ##1 flit_cancel == $past(flit_drop));

  // Flit counts only at its last beat, and only if it is good
  assert_adapter_mainband_record_written_at_flit_end: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst || clear) record_in && !is_68b |-> flit_end);

  assert_adapter_mainband_flit_accepted_only_at_its_end: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst || clear) ##1 rx_good != $past(rx_good) |->
    $past(is_68b || flit_end && !flit_drop));

  // Flit that has started reaches FDI completely, with its verdict, before
  // the gate is reported as shut. A flit may be cut only once the Link has
  // ended, where the Protocol Layer clears its own data path.
  logic rx_clear_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rx_clear_q <= 1'b1;
    else rx_clear_q <= rx_clear;
  end
  wire rx_cut = rx_clear && !rx_clear_q && rx_place_q != 0;
  if (SEPARATE && BEATS > 1) begin : g_cut_in_linkerror
    assert_adapter_mainband_cut_only_with_idle_rx_clock: assert property (
      rx_cut |-> $past(may_cut));
  end else begin : g_never_cut
    assert_adapter_mainband_cut_only_with_idle_rx_clock: assert property (
      !rx_cut);
  end

  // Physical Layer may leave gaps of any length within a flit. A word is
  // certainly missing only once RDI has left Active with the gate shut, as RDI
  // has no words in any other state.
  logic rdi_gone, rdi_left;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {rdi_gone, rdi_left} <= '0;
    end else begin
      rdi_gone <= rx_goes_on && !rdi_active;
      rdi_left <= !rx_wanted && !rx_shut && (rdi_left || !rdi_active);
    end
  end
  assign rx_gives_up = fdi_rx_valid && !rdi_rx_valid && rx_place != 0 &&
    !is_68b && !rx_lost;
  if (BEATS > 1) begin : g_gives_up
    assert_adapter_mainband_flit_filled_only_after_active: assert property (
      @(posedge rx_clk)
      disable iff (rx_rst) rx_gives_up |->
      !rx_wanted && (rdi_left || !SEPARATE && !rdi_active));
  end

  // Flit ends a few edges after the gate is known to be shut. That point is
  // reached in bounded time, even with a clock that rarely toggles.
  localparam int GONE_EDGES = 3;
  logic [5:0] rx_silent;
  always_ff @(posedge rx_clk or posedge rx_begins) begin
    if (rx_begins) rx_silent <= '0;
    else if (rx_open || rdi_rx_valid || rx_place_q == 0 || !rdi_gone) begin
      rx_silent <= '0;
    end else if (rx_silent != '1) rx_silent <= rx_silent + 1'b1;
  end

  assert_adapter_mainband_cut_flit_ends_in_time: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) int'(rx_silent) <= GONE_EDGES + BEATS);
  localparam int GOES_ON_MAX = SEPARATE ? 6 * (3 * SER_RATIO + 8) + 12 : 0;
  logic [12:0] unknown_for;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      unknown_for <= '0;
    end else begin
      unknown_for <= rx_wanted || rx_shut || rx_place == 0 || rx_goes_on ?
        '0 : unknown_for + 13'(unknown_for != '1);
    end
  end

  assert_adapter_mainband_open_flit_seen_by_control_clock: assert property (
      unknown_for <= 13'(GOES_ON_MAX)
  );

  // Control clocks since the last edge of `rx_clk`, which can have several
  // edges in one of them
  logic [3:0] rx_edges, rx_edges_q;
  always_ff @(posedge rx_clk or posedge dom_rst) begin
    if (dom_rst) rx_edges <= '0;
    else rx_edges <= rx_edges + 1'b1;
  end
  wire rx_moves = rx_edges != rx_edges_q;
  logic [9:0] rx_idle;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {rx_edges_q, rx_idle} <= '0;
    end else begin
      rx_edges_q <= rx_edges;
      rx_idle <= rx_moves ? '0 : rx_idle + 10'(rx_idle != '1);
    end
  end

  // With the clock stopped the flit has lost a word, as the remote never stops
  // its clock within a flit. With a running clock the timeout detects it. Each
  // incomplete flit is reported once, as a request for a Retrain or as an
  // error. A flit with all of its beats doesn't count, even if its verdict
  // still waits for an edge.
  wire flit_waits = !rx_wanted && !rx_shut && rx_place != 0;

  // Missing word doesn't matter once RDI has left Active or the Link has
  // ended
  wire word_due = flit_waits && retry_used && rdi_active && !may_cut;
  wire error_due = flit_waits && !retry_used && rdi_active && !may_cut;
  wire loss_error = flit_error && !crossing_report;

  // High for a remote that never leaves a flit incomplete. The flop is
  // undriven, so both cases are covered.
  logic keeps_whole;
  always_ff @(posedge clk) keeps_whole <= keeps_whole;

  // Control clock detects the end of a flit up to four clocks later
  logic [3:0] rx_was_open;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rx_was_open <= '0;
    else rx_was_open <= {rx_was_open[2:0], rx_place != 0};
  end
  wire flit_lately = rx_place != 0 || rx_was_open != '0;
  if (BEATS > 1) begin : g_lost_word
    assert_adapter_mainband_retrain_only_for_open_flit: assert property (
      lost_word |->
      !rx_wanted && !rx_shut && flit_lately && retry_used && rdi_active &&
      !may_cut);

    assert_adapter_mainband_loss_error_only_for_open_flit: assert property (
      loss_error |->
      !rx_wanted && !rx_shut && flit_lately && !retry_used && rdi_active &&
      !may_cut);
  end else begin : g_no_lost_word
    assert_adapter_mainband_no_lost_word_with_one_word_flits: assert property (
      !lost_word && !loss_error);
  end

  // Clock counts as stopped after three times serRatio, and a shutting gate
  // needs some clocks to confirm it. An edge during the report can start a
  // second stop, so the check for a single report starts where the clock has
  // been stopped for some time.
  localparam int LOSS_MAX = 3 * SER_RATIO + 16;
  logic [9:0] word_for, error_for;
  logic [23:0] timeout_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) timeout_q <= '0;
    else timeout_q <= timeout;
  end

  // Error that is reported for another reason at the same time also counts
  logic word_told, error_told, word_rests, error_rests;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {word_for, error_for} <= '0;
      {word_told, error_told, word_rests, error_rests} <= '0;
    end else begin
      word_told <= word_due && (word_told || lost_word);
      error_told <= error_due && (error_told || flit_error);
      word_rests <= word_due && !rx_moves && timeout == timeout_q &&
        (word_rests || lost_word && rx_idle > 10'd5);
      error_rests <= error_due && !rx_moves && timeout == timeout_q &&
        (error_rests || loss_error && rx_idle > 10'd5);
      word_for <= !SEPARATE || !word_due || rx_moves || word_told ||
          lost_word ? '0 :
        word_for + 10'(word_for != '1);
      error_for <= !SEPARATE || !error_due || rx_moves || error_told ||
          flit_error ? '0 :
        error_for + 10'(error_for != '1);
    end
  end

  assert_adapter_mainband_lost_word_reported_with_retry: assert property (
    int'(word_for) <= LOSS_MAX);

  assert_adapter_mainband_lost_word_error_without_retry: assert property (
    int'(error_for) <= LOSS_MAX);

  assert_adapter_mainband_lost_word_reported_once: assert property (
      !(lost_word && word_rests) && !(loss_error && error_rests)
  );

  // Same bound from the point where a flit continues with the gate shut,
  // for any clock behavior. The timer starts once the gate is known to be shut.
  localparam int LATE_MAX = SEPARATE ? 6 * (3 * SER_RATIO + 8) + 16 : 2;
  logic [24:0] word_late, error_late;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {word_late, error_late} <= '0;
    end else begin
      word_late <= !word_due || word_told || lost_word ||
        timeout != timeout_q ? '0 : word_late + 25'(word_late != '1);
      error_late <= !error_due || error_told || flit_error ||
        timeout != timeout_q ? '0 : error_late + 25'(error_late != '1);
    end
  end
  wire [24:0] late_max = 25'(timeout) + 25'(LATE_MAX);

  assert_adapter_mainband_late_word_reported_with_retry: assert property (
      timeout != '0 && timeout == timeout_q |-> word_late <= late_max
  );

  assert_adapter_mainband_late_word_error_without_retry: assert property (
      timeout != '0 && timeout == timeout_q |-> error_late <= late_max
  );

  // Flit that is open as RDI leaves Active is cut without an error. The
  // remote may start a Retrain at any point, and a stream may then lack its
  // pause. A loss from Active before that may still be reported in this clock.
  assert_adapter_mainband_no_loss_report_outside_active: assert property (
      !rdi_active && !crossing_report |-> !flit_error && !lost_word
  );

  // Error that crosses from `rx_clk` belongs to a received word, so the
  // filler beats of a cut flit can't cause it
  assert_adapter_mainband_crossing_error_only_beside_a_word: assert property (
    @(posedge rx_clk)
    disable iff (rx_rst) rx_flit_error |-> rdi_rx_valid || rdi_rx_error);
  wire cut_by_retrain = !rx_wanted && !rx_shut && !rdi_active && !retry_used &&
    !may_cut;
  if (BEATS > 1) begin : g_flit_cut
    cover_adapter_mainband_flit_cut_by_retrain: cover property (
        cut_by_retrain && rx_place != 0 ##[1:$] rx_shut
    );
  end
  if (HAS_68B) begin : g_stream_cut
    // 68B flit isn't visible on FDI before its end
    assert_adapter_mainband_no_loss_error_in_68b_format: assert property (
        is_68b |-> !loss_error
    );
    if (SEPARATE) begin : g_shuts_late
      cover_adapter_mainband_68b_stream_cut_by_retrain: cover property (
          cut_by_retrain && is_68b && stream_open ##[1:$] rx_shut
      );
    end else begin : g_shuts_at_once
      // With one clock a 68B stream shuts together with the gate
      cover_adapter_mainband_68b_stream_cut_by_retrain: cover property (
          is_68b && stream_open && rx_wanted && !retry_used ##1
          !rx_wanted && !rdi_active && rx_shut
      );
    end
  end

  // Compliant remote causes no loss report, even if the gate shuts within its
  // last flit and that flit has just restarted the clock. The clock runs on
  // within a flit. It counts as stopped after 3 times serRatio control clocks
  // without a sign from the clock watch. Such a sign takes up to five edges,
  // and each is sampled up to two clocks late.
  localparam int WORD_CLOCKS = (3 * SER_RATIO - 9) / 5 - 2;
  if (BEATS > 1) begin : g_runs
    assume_adapter_mainband_remote_clock_runs_within_flit: assume property (
        keeps_whole && rx_place != 0 |-> int'(rx_idle) <= WORD_CLOCKS
    );
  end

  // Software sets a timeout that covers a flit and the gaps of the Physical
  // Layer, and doesn't change it within a flit. This holds in every time step.
  logic [24:0] rest_for;
  logic [4:0] waited_lately;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {rest_for, waited_lately} <= '0;
    end else begin
      rest_for <= !flit_waits ? '0 : rest_for + 25'(rest_for != '1);
      waited_lately <= {waited_lately[3:0], flit_waits};
    end
  end
  wire rest_fits = timeout == '0 ||
    !rest_for[24] && rest_for + 25'd8 < 25'(timeout);
  wire timeout_rests = timeout == timeout_q ||
    !flit_waits && waited_lately == '0;
  always_comb begin
    if (keeps_whole && !dom_rst) begin
      assume_adapter_mainband_flit_rest_arrives_before_timeout: assume (
          rest_fits && timeout_rests);
    end
  end

  assert_adapter_mainband_no_loss_report_with_compliant_remote: assert property
      (
      keeps_whole |-> !lost_word && !loss_error
  );

  // LinkReset and Disabled are agreed with the remote, and an error would
  // replace them with LinkError
  assert_adapter_mainband_no_error_after_agreed_link_end: assert property (
      may_cut && !crossing_report |-> !flit_error && !lost_word
  );

  // No output follows during the internal reset either
  assert_adapter_mainband_cut_flit_state_cleared: assert property (
    @(posedge rx_clk) disable iff (rx_rst)
    rx_clear |-> !fdi_rx_valid && !fdi_rx_error);

  // Both gates shut eventually, with either clock stopped or running. RDI
  // accepts beats while it is Active, and after that the sink does.
  if (SEPARATE) begin : g_tx_turns
    // Progress is counted in turns. Each has an edge of `tx_clk` and then one
    // of `clk`. For the second kind RDI also refuses no beat on the first edge.
    // RDI refuses forever only when it isn't Active, and then the sink has to
    // open. Parity that is still due has beats of its own, which don't count.
    logic any_asked, any_done, rdi_asked, rdi_done;
    wire refused = rdi_offer && !rdi_trdy;
    wire any_turn = any_asked == any_done;
    wire rdi_turn = rdi_asked == rdi_done;
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) begin
        {any_asked, rdi_asked} <= '0;
      end else begin
        {any_asked, rdi_asked} <=
          {any_asked ^ any_turn, rdi_asked ^ rdi_turn};
      end
    end
    always_ff @(posedge tx_clk or posedge tx_rst) begin
      if (tx_rst) begin
        {any_done, rdi_done} <= '0;
      end else begin
        any_done <= any_asked;
        if (!refused && !parity_goes) rdi_done <= rdi_asked;
      end
    end

    assert_adapter_mainband_synchronizers_flip_eventually: assert property (
      s_eventually any_turn);

    // Level takes four edges to the other clock and four back, and so does
    // the change before it if that has only just started. A flit also has its
    // remaining beats, and the sink waits for a gate that is still opening.
    localparam int SHUT_MAX = 2 * TX_REST + 22;
    localparam int SINK_MAX = 26, READY_MAX = 45;
    logic [5:0] tx_wait, sink_wait, ready_wait;
    wire ready_due = !gates_wanted && tx_shut && rx_shut && !ready;
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) begin
        {tx_wait, sink_wait, ready_wait} <= '0;
      end else begin
        tx_wait <= tx_gate || tx_shut ? '0 :
          tx_wait + 6'(rdi_turn && tx_wait != '1);
        sink_wait <= !tx_sink || tx_sink_acts ? '0 :
          sink_wait + 6'(any_turn && sink_wait != '1);
        ready_wait <= !ready_due || format_in != format ||
          retry_on_in != retry_on ? '0 :
          ready_wait + 6'(any_turn && ready_wait != '1);
      end
    end

    assert_adapter_mainband_tx_shut_in_time: assert property (
      tx_wait <= 6'(SHUT_MAX));

    assert_adapter_mainband_sink_asserted_in_time: assert property (
      sink_wait <= 6'(SINK_MAX));

    // In Raw Format the gate alone ends an offer, for any behavior of RDI
    assert_adapter_mainband_sink_accepts_fdi_data: assert property (
      @(posedge tx_clk)
      disable iff (tx_rst) tx_sink_acts && !raw |-> !refused);

    assert_adapter_mainband_ready_asserted_in_time: assert property (
      ready_wait <= 6'(READY_MAX));
  end else begin : g_tx_fair
    assume_adapter_mainband_rdi_accepts_eventually: assume property (
      s_eventually rdi_trdy || sink_lately);

    assert_adapter_mainband_tx_shut_in_time: assert property (
        !tx_gate |-> s_eventually (tx_shut || tx_gate)
    );
  end

  // Receive side has a bound that starts where no flit is open, for any
  // clock of the remote. The slowest clock gives a few edges just before each
  // park timeout of three times serRatio, and up to four of them are a round of
  // the clock watch. Two rounds end an opening, and four shut the gate.
  localparam int ROUND = 3 * SER_RATIO + 8;
  localparam int RX_SHUT_MAX = SEPARATE ? 6 * ROUND + 16 : 4;
  logic [12:0] rx_wait;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      rx_wait <= '0;
    end else begin
      rx_wait <= rx_wanted || rx_shut || rx_place_q != 0 ? '0 :
        rx_wait + 13'(rx_wait != '1);
    end
  end

  assert_adapter_mainband_rx_shut_in_time: assert property (
    rx_wait <= 13'(RX_SHUT_MAX));

  ///////////////////////
  // Format and errors //
  ///////////////////////
  // A format is in use once both directions are shut, also with the receive
  // clock stopped
  assert_adapter_mainband_ready_held_while_open: assert property (
      ready ##1 $stable({format, retry_on}) |-> ready
  );
  if (!SEPARATE) begin : g_ready_soon
    assert_adapter_mainband_ready_asserted_in_time: assert property (
        !gates_wanted && tx_shut && rx_shut |->
        s_eventually (ready || gates_wanted ||
          $changed({format, retry_on}))
    );
  end

  // Without Retry no flit has a sequence number, so the engine requests no
  // Retrain
  assert_adapter_mainband_retry_state_idle_without_retry: assert property (
    @(posedge tx_clk)
    disable iff (tx_rst) !engine_on |-> !engine_gives_up);

  // Error enters the crossing on the edge of its word, and the output of the
  // crossing is reported. error_crossing proves that none is lost in between.
  if (SEPARATE) begin : g_error_crosses
    assert_adapter_mainband_flit_error_reported: assert property (
        crossing_error == rx_flit_error && (!crossing_report || flit_error)
    );

    assert_adapter_mainband_error_report_rearmed: assert property (
      crossing_rearm == rx_clear);

    // error_crossing assumes that no error arrives during the rearm
    assert_adapter_mainband_crossing_error_low_during_rearm: assert property (
      @(posedge rx_clk)
      crossing_rearm |-> !crossing_error);
  end else begin : g_error_at_once
    assert_adapter_mainband_flit_error_reported: assert property (
        crossing_report == rx_flit_error && (!crossing_report || flit_error)
    );
  end

  ////////////
  // Covers //
  ////////////
  if (BEATS > 1) begin : g_many_beats
    cover_adapter_mainband_tx_shut_in_flit: cover property (
        tx_in_flit && $fell(tx_gate) ##[1:$] tx_shut
    );

    cover_adapter_mainband_flit_cut: cover property (@(posedge rx_clk)
      rx_place != 0 && !rx_wanted ##[1:$] flit_cancel);
  end
  if (SEPARATE && BEATS > 1) begin : g_rests
    // Flit without its next word, and a dropped flit whose cancel is pending
    logic drop_waits;
    always_ff @(posedge rx_clk or posedge rx_rst) begin
      if (rx_rst) drop_waits <= 1'b0;
      else drop_waits <= flit_end && flit_drop;
    end

    // Remote that violates the spec in Active
    cover_adapter_mainband_lost_word: cover property (
      !keeps_whole && lost_word);

    cover_adapter_mainband_loss_error: cover property (
      !keeps_whole && loss_error);

    cover_adapter_mainband_clock_stops_behind_nop: cover property (
        drop_waits && rx_at_rest && !rx_wanted && !rx_shut ##[1:$]
        drop_waits && rx_shut
    );
  end

  cover_adapter_mainband_adapter_flit: cover property (@(posedge tx_clk)
    rdi_beat && own_beat ##[1:$] rdi_beat && !own_beat);

  cover_adapter_mainband_tx_beat: cover property (
    @(posedge tx_clk) !raw && rdi_beat);

  cover_adapter_mainband_rx_flit: cover property (@(posedge rx_clk)
    flit_end && !flit_drop ##1 fdi_rx_valid);

  cover_adapter_mainband_flit_after_second_link_up: cover property (
      $rose(rx_wanted) ##[1:$] rx_shut ##[1:$] $rose(rx_wanted)
  );

  cover_adapter_mainband_format_changes: cover property (
      !raw && ready ##1 $changed(format) && !raw ##[1:$] ready
  );

  cover_adapter_mainband_error: cover property (flit_error);

endmodule
