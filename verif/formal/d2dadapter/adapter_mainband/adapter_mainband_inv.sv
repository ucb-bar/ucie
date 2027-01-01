// Proof helpers for the build with one clock. They relate the gates of the
// mainband, the two flit paths and Retry. The build with three clocks has its
// own helpers, as each crossing adds delay there.

module adapter_mainband_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
#(
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic rst,

  // Signals of the checker
  input logic gates_wanted,
  input format_t format,
  input logic retry_on,
  input format_t used,
  input logic retry_used,
  input logic tx_gate,
  input logic tx_sink,
  input logic tx_closed,
  input logic tx_shut,
  input logic rdi_trdy,
  input logic parity_goes,
  input logic sink_lately,
  input logic [BEAT_W-1:0] tx_place,
  input logic [BEAT_W-1:0] own_place,
  input logic rx_closed,
  input logic rx_lost,
  input logic [BEAT_W-1:0] rx_place,
  input logic [BEAT_W-1:0] rx_place_q,
  input logic [7:0] settings_flitTime,

  // Signals of the Adapter
  input logic gates_shut,
  input logic [3:0] in_use,
  input logic in_use_retry,
  input logic engine_on,
  input logic [7:0] engine_flits,
  input logic [7:0] engine_unacked,
  input logic engine_scheduled,
  input logic engine_replaying,
  input logic fresh,
  input logic clear,
  input logic rx_wanted,
  input logic [3:0] at_tx,
  input logic at_tx_retry,
  input logic gate,
  input logic sink,
  input logic hold,
  input logic busy_256b,
  input logic fdi_offer,
  input logic [7:0] flit_time,
  input logic committed,
  input logic [2:0] kind,
  input logic tx_parity,
  input logic parity_on,
  input logic [4:0] parity_in_use,
  input logic [4:0] parity_agreed,
  input logic rx_shut,
  input logic rx_failed,

  // Flit that continues with the gate shut, and its reports
  input logic [23:0] goes_for,
  input logic word_q,
  input logic error_q,
  input logic [24:0] rest_for,
  input logic [24:0] word_late,
  input logic [24:0] error_late,
  input logic word_due,
  input logic error_due,
  input logic word_told,
  input logic error_told,
  input logic [5:0] rx_silent,

  // Flops of the parity checker
  input logic parity_tx,
  input logic parity_rx,
  input logic [2:0] parity_inserts,
  input logic off_followed,
  input logic was_on,
  input logic [2:0] first_inserts,
  input logic [1:0] errors,
  input logic [1:0] told,
  input logic [2:0] untold,
  input logic lane_error,
  input logic lane_seen,
  input logic record_valid,
  input logic [7:0] record_good,
  input logic [7:0] rx_good,
  input logic [7:0] rx_count
);

  logic [BEAT_W-1:0] dut_tx_place, dut_rx_place;
  logic flit_is_open;
  if (BEATS > 1) begin : g_many_beats
    assign flit_is_open = AdapterMainbandView.dut.flitIsOpen;
    assign dut_tx_place = AdapterMainbandView.dut.flitTx.place;
    assign dut_rx_place = AdapterMainbandView.dut.rx.place;
  end else assign {dut_tx_place, dut_rx_place, flit_is_open} = '0;

  function automatic logic [3:0] levels(input format_t f);
    return {f[END_HEADER], f[START_HEADER], f[LAT_OPT], f[LAT_OPT_OPTIONAL]};
  endfunction

  // Path of the 68B stream, which is idle while another format is in use
  logic use_68b, on_68b, held_68b, in_stream;
  logic [2:0] kind_68b;
  logic [2:0] zeros_68b;
  logic [4:0] slot_68b;
  logic pause_68b, busy_68b, failed_68b;
  logic [7:0] good_68b, count_68b;
  if (FORMATS[FLIT_68B]) begin : g_68b
    assign use_68b = AdapterMainbandView.dut.inUse_flit68;
    assign on_68b = AdapterMainbandView.dut.flit68Tx.io_on;
    assign held_68b = AdapterMainbandView.dut.flit68Tx.committed;
    assign in_stream = AdapterMainbandView.dut.flit68Tx.inStream;
    assign kind_68b = {AdapterMainbandView.dut.flit68Tx.kindHeld_nop,
      AdapterMainbandView.dut.flit68Tx.kindHeld_replay,
      AdapterMainbandView.dut.flit68Tx.kindHeld_payload};
    assign pause_68b = AdapterMainbandView.dut.flit68Tx.pauseHeld;
    assign zeros_68b = 3'(AdapterMainbandView.dut.flit68Tx.zerosLeft);
    assign slot_68b = 5'(AdapterMainbandView.dut.flit68Tx.slot);
    assign busy_68b = AdapterMainbandView.dut.flit68Tx.io_busy;
    assign failed_68b = AdapterMainbandView.dut.rx68.failed;
    assign good_68b = AdapterMainbandView.dut.rx68.state_good;
    assign count_68b = AdapterMainbandView.dut.rx68.state_count;
  end else begin : g_only_256b
    assign {use_68b, on_68b, held_68b, in_stream, kind_68b, pause_68b,
            zeros_68b, slot_68b, busy_68b, failed_68b} = '0;
    assign {good_68b, count_68b} = '1;
  end
  wire any_use = use_68b || in_use != '0;
  wire busy = busy_256b || busy_68b;

  // Stream stops only with its pause, and continues until then
  wire i_stream = (!(held_68b || in_stream) ||
      busy && use_68b && !gates_shut) &&
    (in_stream || slot_68b == 0 && zeros_68b == 0) &&
    (zeros_68b == 0 || slot_68b == 0) &&
    (!held_68b || kind_68b == 0 && !pause_68b ||
      zeros_68b == 0 && slot_68b != 5'(N_BYTES / 4)) &&
    (!held_68b || $onehot0({pause_68b, kind_68b}) &&
      (kind_68b != 0 || in_stream)) &&
    (!(held_68b && (kind_68b[1] || kind_68b[2] && !in_stream)) ||
      in_use_retry) &&
    (!held_68b || kind_68b != 0 || pause_68b || zeros_68b != 0 ||
      slot_68b == 5'(N_BYTES / 4)) &&
    (!(held_68b && kind_68b[0]) || fdi_offer) &&
    (!tx_closed || !held_68b && !in_stream);

  // Format in use is the one that the gates were opened with, on both
  // clocks
  wire i_format = !(gates_wanted || !gates_shut) ||
    in_use == levels(used) && at_tx == in_use &&
    use_68b == used[FLIT_68B] && on_68b == use_68b &&
    in_use_retry == retry_used && at_tx_retry == in_use_retry;
  wire i_built = is_format_built(format, FORMATS) &&
    is_format_built(used, FORMATS) && $onehot0({use_68b, in_use}) &&
    $onehot0({on_68b, at_tx});
  wire i_retry_has_flits = (!retry_on || format != '0) &&
    (!retry_used || used != '0) && (!in_use_retry || any_use);

  // Only one gate is open at a time, and the Retry settings are valid before it
  // opens
  wire i_one_gate = !(tx_gate && tx_sink) && !(gate && sink) &&
    !(hold && sink);
  wire i_settings =
    (flit_time != 0 || !gate && !hold && !busy && !tx_parity) &&
    (settings_flitTime != 0 || !tx_gate);
  wire i_sink = !sink || sink_lately;

  // Flit in progress
  wire i_on_way = (dut_tx_place == 0 || committed) &&
    (!committed || busy && $onehot(kind) && in_use != '0 && !gates_shut) &&
    (!committed || (kind[0] ? fdi_offer : in_use_retry));
  wire i_open = !gate || !gates_shut;
  wire i_tx_place = tx_place == (committed && kind[0] ? dut_tx_place : '0);
  wire i_own_place = used[FLIT_68B] ?
    own_place == 0 || !held_68b && !in_stream && !gate && sink_lately :
    own_place == (committed && !kind[0] ? dut_tx_place : '0) ||
    !committed && !gate && sink_lately;
  wire i_tx_closed = !tx_closed || !gate && !busy && !committed;

  // Parity follows a beat, and all other beats wait for it
  wire flits_go = tx_gate || rx_wanted || !rx_shut || gate || hold || busy ||
    tx_parity;
  wire i_parity_use = !flits_go ||
    parity_on == parity_in_use[4] && parity_in_use == parity_agreed;
  wire i_parity = !tx_parity ||
    parity_on && !tx_closed && !gates_shut && in_use == levels(used) &&
    use_68b == used[FLIT_68B];

  // Receive side
  wire i_rx_place = rx_closed ? dut_rx_place == 0 && rx_place == 0 :
    dut_rx_place == rx_place &&
    (used[FLIT_68B] ? failed_68b : rx_failed) == rx_lost;
  wire i_rx_place_q = rx_place_q == dut_rx_place;
  wire i_rx_shut = !(rx_shut || in_use == '0) || dut_rx_place == 0;

  // Every sequence number from the receive side is nonzero
  wire i_numbers = rx_good != 0 && rx_count != 0 &&
    good_68b != 0 && count_68b != 0 &&
    (!record_valid || record_good != 0);

  // Without Retry the engine counts nothing, and it is idle at the start of a
  // new Link
  wire at_rest = engine_flits == 0 && engine_unacked == 0 &&
    !engine_scheduled && !engine_replaying;
  wire i_rests = at_rest || retry_used && !fresh;
  wire i_no_record = !record_valid || retry_used && !fresh;
  wire i_fresh = !(fresh || clear) || !gate && !busy &&
    (rx_shut || rx_wanted) && !(clear && (tx_gate || rx_wanted));

  // Timer of a flit that continues with the gate shut
  wire i_goes_on = flit_is_open == (dut_rx_place != 0) &&
    goes_for == (rest_for > 25'(24'hFFFFFF) ? '1 : rest_for[23:0]) &&
    word_late <= rest_for && error_late <= rest_for &&
    (!(word_q && word_due) || word_told) &&
    (!(error_q && error_due) || error_told);
  wire i_silent = rx_place == 0 ? rx_silent <= 6'(BEATS + 1) :
    rx_silent <= 6'd1 || rx_lost && rx_silent <= 6'(rx_place) + 6'd1;

  // Parity turns on only from the off state, and always with the requested
  // number of bytes
  function automatic logic fits(input logic [2:0] code);
    return code < 3 && (64 << code) >= N_BYTES;
  endfunction
  wire i_inserts = (!(parity_tx || parity_rx) || fits(parity_inserts)) &&
    (!parity_in_use[4] || fits(parity_in_use[2:0])) &&
    (!(parity_tx && parity_in_use[4]) ||
      parity_in_use[2:0] == parity_inserts) &&
    (!off_followed ||
      {parity_on, parity_in_use[4]} == '0 &&
      parity_in_use[2:0] == parity_inserts) &&
    (parity_on == parity_in_use[4] || gates_shut && !tx_parity) &&
    (!(was_on && parity_on && parity_in_use[4]) ||
      first_inserts == parity_in_use[2:0]);

  // Lane error is reported in the clock in which it appears
  wire i_errors = 2'(errors - told) == 2'(lane_error && !lane_seen) &&
    untold == 0;

  // Each clock in which RDI or the sink accepts a beat brings the gate closer
  // to shut, and the number of beats is bounded. RDI may take any time, and
  // parity that is still due has beats of its own.
  localparam int TX_REST = FORMATS[FLIT_68B] && BEATS < 8 ? 8 : BEATS;
  wire tx_turn = rdi_trdy || sink && !parity_goes;
  logic [4:0] tx_turns;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tx_turns <= '0;
    end else begin
      tx_turns <= tx_gate || tx_shut ? '0 :
        tx_turns + 5'(tx_turn && tx_turns != '1);
    end
  end

  assert_adapter_mainband_inv_tx_shut_within_bounded_turns: assert property (@(posedge clk)
    disable iff (rst) tx_turns <= 5'(TX_REST + 4));

  assert_adapter_mainband_inv_turn_comes_while_sink_held: assert property (@(posedge clk)
    disable iff (rst) tx_sink |-> ##[0:4] tx_turn || tx_gate || tx_shut);

  // Stream ends with its last full beat, a pause and the zeros of that pause,
  // at most five beats
  wire [4:0] beats_left = committed ? 5'(BEATS - int'(dut_tx_place)) :
    zeros_68b != 0 ? 5'(zeros_68b) :
    held_68b && kind_68b != 0 ? 5'd8 :
    in_stream ? (slot_68b == 5'(N_BYTES / 4) ? 5'd7 : 5'd6) : 5'd0;
  wire i_turns = tx_gate || tx_shut ||
    (gate ? tx_turns <= 5'd2 :
      int'(tx_turns) + int'(beats_left) + int'(busy) <= TX_REST + 3);

  // Helpers depend on each other, so they are one property
  assert_adapter_mainband_inv_registers_match_reference: assert property (
    @(posedge clk) disable iff (rst)
    i_format && i_built && i_retry_has_flits && i_one_gate && i_settings &&
    i_sink && i_on_way && i_open && i_tx_place && i_own_place &&
    i_tx_closed && i_rx_place && i_rx_place_q && i_rx_shut && i_numbers &&
    i_rests && i_no_record && i_fresh && i_stream && i_parity && i_parity_use &&
    i_goes_on && i_silent && i_inserts && i_errors &&
    i_turns);

endmodule

bind AdapterMainbandView adapter_mainband_inv u_inv (
  .clk, .rst(dom_rst), .gates_wanted(u_fv.gates_wanted), .format, .retry_on,
  .used(u_fv.used), .retry_used(u_fv.retry_used),
  .tx_gate, .tx_sink,
  .tx_closed(u_fv.tx_closed), .tx_shut, .rdi_trdy(u_fv.rdi_trdy),
  .parity_goes(u_fv.parity_goes), .sink_lately(u_fv.sink_lately),
  .tx_place(u_fv.tx_place), .own_place(u_fv.own_place),
  .rx_closed(u_fv.rx_closed), .rx_lost(u_fv.rx_lost),
  .rx_place(u_fv.rx_place), .rx_place_q(u_fv.rx_place_q),
  .settings_flitTime,
  .gates_shut(dut.gatesShut),
  .in_use({dut.inUse_endHeader, dut.inUse_startHeader, dut.inUse_latOpt,
    dut.inUse_latOptOptional}),
  .in_use_retry(dut.retryOn), .engine_on(u_fv.engine_on),
  .engine_flits(dut.retryTx.flitsSent),
  .engine_unacked(8'(dut.retryTx.unacked)),
  .engine_scheduled(dut.retryTx.scheduled),
  .engine_replaying(dut.retryTx.replaying), .fresh(u_fv.fresh),
  .clear, .rx_wanted,
  .at_tx({dut.flitTx.io_format_endHeader, dut.flitTx.io_format_startHeader,
    dut.flitTx.io_format_latOpt, dut.flitTx.io_format_latOptOptional}),
  .at_tx_retry(dut.onTx.cmd), .gate(dut.txGate.cmd), .sink(dut.txSink.cmd),
  .hold(dut.hold.cmd), .busy_256b(dut.flitTx.io_busy),
  .fdi_offer(u_fv.fdi_offer),
  .flit_time(dut.settings_flitTime), .committed(dut.flitTx.committed),
  .kind({dut.flitTx.kindHeld_nop, dut.flitTx.kindHeld_replay,
    dut.flitTx.kindHeld_payload}),
  .tx_parity(dut.parityTx.isParity), .parity_on(dut.parityTx.io_on),
  .parity_in_use(dut.parityInUse), .parity_agreed(u_parity.agreed),
  .rx_shut, .rx_failed(dut.rx.failed),
  .goes_for(dut.tookTooLong_cycles),
  .word_q(dut.io_state_flit_retry_lostWord_REG),
  .error_q(dut.io_state_flit_error_REG), .rest_for(u_fv.rest_for),
  .word_late(u_fv.word_late), .error_late(u_fv.error_late),
  .word_due(u_fv.word_due), .error_due(u_fv.error_due),
  .word_told(u_fv.word_told), .error_told(u_fv.error_told),
  .rx_silent(u_fv.rx_silent), .parity_tx, .parity_rx, .parity_inserts,
  .off_followed(u_parity.off_followed), .was_on(u_parity.was_on),
  .first_inserts(u_parity.first_inserts), .errors(u_parity.errors),
  .told(u_parity.told), .untold(u_parity.untold),
  .lane_error(u_parity.rx_error),
  .lane_seen(dut.io_state_flit_parity_errors_REG[u_parity.lane]),
  .record_valid(dut.records.io_out_valid),
  .record_good(dut.records.io_out_bits_good),
  .rx_good(dut.rx.state_good), .rx_count(dut.rx.state_count));
