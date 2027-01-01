// Binds the proof helpers of adapter_mainband_sep_inv.sv to the build that also
// has the 68B format, and adds helpers for its stream

package stream_rest_pkg;
  // Most beats that are sent after the gate shuts. These are a flit, its end,
  // the header of the pause and five beats of zeros.
  localparam int MOST_BEATS = 8;
endpackage

// Stream keeps the echo of the transmit gate high, and each beat reduces
// the number of beats that remain
module stream_in_use_inv
  import verif_cfg_pkg::*;
  import stream_rest_pkg::*;
(
  input logic rst,
  input logic tx_rst,
  input logic on,
  input logic retry_on,
  input logic sink,
  input logic busy,
  input logic held,
  input logic [2:0] kind,
  input logic pause,
  input logic in_stream,
  input logic [4:0] slot,
  input logic [2:0] zeros,
  input logic [1:0] chunk_place,
  input logic offer_owed,
  input logic closed,
  input logic gate_cmd,
  input logic [5:0] gate_edges
);

  localparam int SLOTS = N_BYTES / 4;
  wire full = slot == 5'(SLOTS);
  wire is_flit = held && kind != 0;

  // Header, two beats of zeros and then the rest of 256B
  function automatic logic [5:0] pause_beats(input logic [1:0] place);
    return 6'd3 + 6'(2'(~place - 2'd2));
  endfunction
  wire ends_full = slot == 5'(SLOTS - 1);
  wire [5:0] left = zeros != 0 ? 6'(zeros) :
    full ? 6'd1 + pause_beats(chunk_place + 2'd1) :
    is_flit ? 6'd1 + 6'(ends_full) +
      pause_beats(chunk_place + 2'd1 + 2'(ends_full)) :
    in_stream ? pause_beats(chunk_place) : 6'd0;

  default disable iff (rst);

  // Helpers depend on each other, so they are one property
  assert_adapter_mainband_inv_stream_registers_match_reference: assert property
      (
      (!(held || in_stream) || busy && on) &&
      (in_stream || slot == 0 && zeros == 0 && chunk_place == 0) &&
      (zeros == 0 || slot == 0 && 2'(zeros) + chunk_place == 2'd0) &&
      slot <= 5'(SLOTS) &&
      (!held || $onehot0({pause, kind}) && (kind != 0 || in_stream)) &&
      (!held || (kind == 0 && !pause) == (zeros != 0 || full)) &&
      (!(held && (kind[1] || kind[2] && !in_stream)) || retry_on)
  );

  assert_adapter_mainband_inv_held_payload_has_fdi_offer: assert property (
      held && kind[0] && !sink |-> offer_owed
  );

  assert_adapter_mainband_inv_stream_idle_when_shut: assert property (
    closed |-> !held && !in_stream);

  assert_adapter_mainband_inv_stream_ends_after_gate_shut: assert property (
      !gate_cmd && gate_edges >= 6'd4 && (held || in_stream) |->
      gate_edges + left <= 6'(MOST_BEATS + 4)
  );

endmodule

bind D2DMainbandModule stream_in_use_inv u_stream_inv (
  .rst(reset), .tx_rst(io_clkRst_txDivRst), .on(flit68Tx.io_on),
  .retry_on(flit68Tx.io_retryOn), .sink(flit68Tx.io_sink),
  .busy(flit68Tx.io_busy), .held(flit68Tx.committed),
  .kind({flit68Tx.kindHeld_nop, flit68Tx.kindHeld_replay,
    flit68Tx.kindHeld_payload}),
  .pause(flit68Tx.pauseHeld), .in_stream(flit68Tx.inStream),
  .slot(5'(flit68Tx.slot)), .zeros(3'(flit68Tx.zerosLeft)),
  .chunk_place(flit68Tx.chunkPlace),
  .offer_owed(AdapterMainbandView.u_fv.offer_owed),
  .closed(AdapterMainbandView.u_fv.tx_closed),
  .gate_cmd(txGate.cmd), .gate_edges(txGate.u_inv.edges));

bind SettledLevel : AdapterMainbandView.dut.txGate level_round_inv #(
  // The rest of a flit is sent first
  .FOLLOWS(stream_rest_pkg::MOST_BEATS + 5)
) u_inv (
  .clk(clock), .rst(reset), .to_clk(io_dstClock), .to_rst(io_dstReset),
  .cmd(cmd), .there_1(out_REG), .there_2(out_REG_1), .there_3(out),
  .echo(io_echo), .back_1(settled_REG), .back_2(settled_REG_1),
  .back_3(settled_REG_2), .desired(io_desired),
  .asked(AdapterMainbandView.u_fv.g_tx_turns.rdi_asked),
  .done(AdapterMainbandView.u_fv.g_tx_turns.rdi_done));

// Gate opens with any edge, whether RDI accepts beats or not
bind SettledLevel : AdapterMainbandView.dut.txGate level_round_inv #(
  .FOLLOWS(5), .RISES_ONLY(1'b1)
) u_open_inv (
  .clk(clock), .rst(reset), .to_clk(io_dstClock), .to_rst(io_dstReset),
  .cmd(cmd), .there_1(out_REG), .there_2(out_REG_1), .there_3(out),
  .echo(io_echo), .back_1(settled_REG), .back_2(settled_REG_1),
  .back_3(settled_REG_2), .desired(io_desired),
  .asked(AdapterMainbandView.u_fv.g_tx_turns.any_asked),
  .done(AdapterMainbandView.u_fv.g_tx_turns.any_done));
bind SettledLevel_1 level_round_inv u_inv (
  .clk(clock), .rst(reset), .to_clk(io_dstClock), .to_rst(io_dstReset),
  .cmd(cmd), .there_1(out_REG), .there_2(out_REG_1), .there_3(out),
  .echo(out), .back_1(settled_REG), .back_2(settled_REG_1),
  .back_3(settled_REG_2), .desired(io_desired),
  .asked(AdapterMainbandView.u_fv.g_tx_turns.any_asked),
  .done(AdapterMainbandView.u_fv.g_tx_turns.any_done));

bind D2DMainbandModule rx_gate_inv u_gate_inv (
  .clk(clock), .rst(reset), .rx_clk(io_clkRst_rxDivClk),
  .rx_rst(io_clkRst_rxDivRst),
  .flip(rxClockWatch.flip), .flip_1(rxClockWatch.flip_REG),
  .flip_2(rxClockWatch.flip_REG_1), .flip_3(rxClockWatch.flip_REG_2),
  .sign_1(rxClockWatch.echo_REG), .sign_2(rxClockWatch.echo_REG_1),
  .sign_3(rxClockWatch.echo_REG_2), .sign_q(rxClockWatch.change_REG),
  .active(rxGate.active), .active_q(rxGate.moved_REG),
  .parked(rxGate.parked), .parked_shut(rxGate.parkedShut),
  .cleared(rxGate.cleared), .waited(rxGate.waited),
  .signs(rxGate.signs), .want(rxGate.io_want),
  .quiet(rxClockWatch.quiet), .clock_parked(rxClockWatch.parkedReg),
  .late_1(rxDevice_late_REG),
  .late_2(rxDevice_late_REG_1), .late_3(rxDevice_late),
  .echo_1(rxGate.echo_REG),
  .echo_2(rxGate.echo_REG_1), .echo_3(rxGate.echo),
  .is_flit(rx.isFlit), .open(rxDevice_open),
  .failed(rx.failed),
  .fails(AdapterMainbandView.u_fv.is_68b ? rx68.failed : rx.failed),
  .seen_lost(AdapterMainbandView.u_fv.rx_lost),
  .seen_was_open(AdapterMainbandView.u_fv.rx_was_open),
  .cancel(rx.io_verdict_cancel_REG), .busy(rxGate_io_tail_busy_REG),
  .busy_1(rxGate.busy_REG), .busy_2(rxGate.busy_REG_1),
  .busy_3(rxGate.busy),
  .is_open_1(rxGate.isOpen_REG), .is_open_2(rxGate.isOpen_REG_1),
  .is_open_3(rxGate.isOpen), .opens_on(rx.io_openNext),
  .open_quiet(10'(rxGate.quiet)),
  .gone(isOver), .gone_1(rx_io_over_REG),
  .gone_2(rx_io_over_REG_1), .gone_3(rx_io_over_REG_2),
      .goes_on(rxGate.io_tail_goesOn),
  .goes_for(tookTooLong_cycles),
  .timeout(AdapterMainbandView.timeout),
  .timeout_q(AdapterMainbandView.u_fv.timeout_q),
  .seen_gone(AdapterMainbandView.u_fv.rdi_gone),
  .seen_left(AdapterMainbandView.u_fv.rdi_left),
  .unknown_for(AdapterMainbandView.u_fv.unknown_for),
  .word_late(AdapterMainbandView.u_fv.word_late),
  .error_late(AdapterMainbandView.u_fv.error_late),
  .rest_for(AdapterMainbandView.u_fv.rest_for),
  .waited_lately(AdapterMainbandView.u_fv.waited_lately),
  .rdi_valid(rx.io_rdi_valid),
  .seen_silent(AdapterMainbandView.u_fv.rx_silent),
  .keeps_whole(AdapterMainbandView.u_fv.keeps_whole),
  .rx_idle(AdapterMainbandView.u_fv.rx_idle),
  .rx_moves(AdapterMainbandView.u_fv.rx_moves),
  .edges_now(4'(AdapterMainbandView.u_fv.rx_edges -
                AdapterMainbandView.u_fv.rx_edges_q)),
  .edges_model(4'(AdapterMainbandView.u_clocks.rx_edges -
                  AdapterMainbandView.u_clocks.rx_seen)),
  .waits(rxGate.io_tail_waits), .word_q(io_state_flit_retry_lostWord_REG),
  .error_q(io_state_flit_error_REG),
  .word_due(AdapterMainbandView.u_fv.word_due),
  .error_due(AdapterMainbandView.u_fv.error_due),
  .word_for(AdapterMainbandView.u_fv.word_for),
  .error_for(AdapterMainbandView.u_fv.error_for),
  .word_told(AdapterMainbandView.u_fv.word_told),
  .error_told(AdapterMainbandView.u_fv.error_told),
  .word_rests(AdapterMainbandView.u_fv.word_rests),
  .error_rests(AdapterMainbandView.u_fv.error_rests),
  .seen_wait(AdapterMainbandView.u_fv.rx_wait),
  .seen_place(AdapterMainbandView.u_fv.rx_place_q),
  .seen_now(AdapterMainbandView.u_fv.rx_place),
  .seen_closed(AdapterMainbandView.u_fv.rx_closed_q));

bind D2DMainbandModule format_in_use_inv #(.LEVELS(6)) u_format_inv (
  .rst(reset), .tx_rst(io_clkRst_txDivRst),
  .gates_wanted(AdapterMainbandView.u_fv.gates_wanted),
  .used(AdapterMainbandView.u_fv.used),
  .retry_used(AdapterMainbandView.u_fv.retry_used), .rx_shut(io_state_rxShut),
  .in_use({retryOn, inUse_flit68, inUse_endHeader, inUse_startHeader,
           inUse_latOpt, inUse_latOptOptional}),
  .tx_cmd({onTx.cmd, txFollows_cross.cmd, txFollows_cross_1.cmd,
           txFollows_cross_2.cmd, txFollows_cross_3.cmd,
           txFollows_cross_4.cmd}),
  .tx_settled({onTx.settled, txFollows_cross.settled, txFollows_cross_1.settled,
               txFollows_cross_2.settled, txFollows_cross_3.settled,
               txFollows_cross_4.settled}),
  .at_tx({onTx.out, flit68Tx.io_on, flitTx.io_format_endHeader,
          flitTx.io_format_startHeader, flitTx.io_format_latOpt,
          flitTx.io_format_latOptOptional}),
  .gate_cmd(txGate.cmd), .gate_settled(txGate.settled),
  .sink_cmd(txSink.cmd), .sink_settled(txSink.settled),
  .busy(flitTx.io_busy), .committed(flitTx.committed),
  .payload(flitTx.kindHeld_payload),
  .seen_place(int'(AdapterMainbandView.u_fv.tx_place)),
  .seen_own(int'(AdapterMainbandView.u_fv.own_place)),
  .gate_edges(txGate.u_inv.edges), .gate_waits(txGate.u_inv.waits_now),
  .tx_gate(AdapterMainbandView.tx_gate), .tx_sink(AdapterMainbandView.tx_sink),
  .sink_acts(txSink.out), .sink_seen(txSink.u_inv.back_new),
  .sink_held(txGate.cmd && !txGate.settled),
  .gate_opens(txGate.u_open_inv.age_now),
  .sink_waits(txSink.u_inv.waits_now), .sink_arrived(txSink.u_inv.arrived),
  .format_wanted({io_state_flit_retry_on, io_state_flit_format_flit68,
                  io_state_flit_format_endHeader,
                  io_state_flit_format_startHeader, io_state_flit_format_latOpt,
                  io_state_flit_format_latOptOptional}),
  .follow_arrived({onTx.u_inv.arrived, txFollows_cross.u_inv.arrived,
    txFollows_cross_1.u_inv.arrived,
    txFollows_cross_2.u_inv.arrived,
    txFollows_cross_3.u_inv.arrived,
    txFollows_cross_4.u_inv.arrived}),
  .follow_waits({onTx.u_inv.waits_now, txFollows_cross.u_inv.waits_now,
    txFollows_cross_1.u_inv.waits_now,
    txFollows_cross_2.u_inv.waits_now,
    txFollows_cross_3.u_inv.waits_now,
    txFollows_cross_4.u_inv.waits_now}),
  .ready_due(AdapterMainbandView.u_fv.g_tx_turns.ready_due),
  .tx_wait(AdapterMainbandView.u_fv.g_tx_turns.tx_wait),
  .sink_wait(AdapterMainbandView.u_fv.g_tx_turns.sink_wait),
  .ready_wait(AdapterMainbandView.u_fv.g_tx_turns.ready_wait));

bind D2DMainbandModule parity_follows_inv u_follows_inv (
  .rst(reset), .due(AdapterMainbandView.u_parity.follow_due),
  .follow_wait(AdapterMainbandView.u_parity.follow_wait),
  .wanted(AdapterMainbandView.u_parity.wanted), .in_use(parityInUse),
  .has_changed(hasChanged),
  .sink_arrived(txSink.u_inv.arrived), .sink_waits(txSink.u_inv.waits_now),
  .on_arrived(parityOnTx.u_inv.arrived),
  .on_waits(parityOnTx.u_inv.waits_now));

bind D2DMainbandModule retry_gate_inv #(.SETTINGS(26)) u_retry_inv (
  .rst(reset), .tx_clk(io_clkRst_txDivClk), .tx_rst(io_clkRst_txDivRst),
  .tx_gate(io_state_txGate),
  .wanted_flitTime(io_state_flit_retry_settings_flitTime),
  .gate_cmd(txGate.cmd), .gate_settled(txGate.settled),
  .gate_way({txGate.cmd, txGate.u_inv.there_new, txGate.out_REG,
             txGate.u_inv.there_old, txGate.out_REG_1, txGate.out}),
  .hold_cmd(hold.cmd), .hold_settled(hold.settled),
  .hold_way({hold.cmd, hold.u_inv.there_new, hold.out_REG,
             hold.u_inv.there_old, hold.out_REG_1, hold.out}),
  .epoch(epoch), .epoch_cmd(epochTx.cmd), .epoch_settled(epochTx.settled),
  .rx_number_rst(rx.io_retry_reset), .rx_good(rx.state_good),
  .rx_count(rx.state_count),
  .settings({settings_fillNops, settings_flitTime, settings_ignoreTime}),
  .stage_1({
    atTx_REG_15, atTx_REG_12, atTx_REG_9, atTx_REG_6, atTx_REG_3, atTx_REG,
    atTx_REG_75, atTx_REG_72, atTx_REG_69, atTx_REG_66, atTx_REG_63,
    atTx_REG_60, atTx_REG_57, atTx_REG_54, atTx_REG_51, atTx_REG_48,
    atTx_REG_45, atTx_REG_42, atTx_REG_39, atTx_REG_36, atTx_REG_33,
    atTx_REG_30, atTx_REG_27, atTx_REG_24, atTx_REG_21, atTx_REG_18}),
  .stage_2({
    atTx_REG_16, atTx_REG_13, atTx_REG_10, atTx_REG_7, atTx_REG_4, atTx_REG_1,
    atTx_REG_76, atTx_REG_73, atTx_REG_70, atTx_REG_67, atTx_REG_64,
    atTx_REG_61, atTx_REG_58, atTx_REG_55, atTx_REG_52, atTx_REG_49,
    atTx_REG_46, atTx_REG_43, atTx_REG_40, atTx_REG_37, atTx_REG_34,
    atTx_REG_31, atTx_REG_28, atTx_REG_25, atTx_REG_22, atTx_REG_19}),
  .stage_3({
    atTx_REG_17, atTx_REG_14, atTx_REG_11, atTx_REG_8, atTx_REG_5, atTx_REG_2,
    atTx_REG_77, atTx_REG_74, atTx_REG_71, atTx_REG_68, atTx_REG_65,
    atTx_REG_62, atTx_REG_59, atTx_REG_56, atTx_REG_53, atTx_REG_50,
    atTx_REG_47, atTx_REG_44, atTx_REG_41, atTx_REG_38, atTx_REG_35,
    atTx_REG_32, atTx_REG_29, atTx_REG_26, atTx_REG_23, atTx_REG_20}));

bind D2DMainbandModule link_rest_inv u_rest_inv (
  .rst(reset), .tx_clk(io_clkRst_txDivClk), .tx_rst(io_clkRst_txDivRst),
  .tx_reset(records.reset), .rx_rst(io_clkRst_rxDivRst),
  .fresh(AdapterMainbandView.u_fv.fresh),
  .clear(io_state_flit_retry_clear),
  .retry_used(AdapterMainbandView.u_fv.retry_used),
  .tx_closed(AdapterMainbandView.u_fv.tx_closed),
  .tx_gate(AdapterMainbandView.tx_gate), .gate_cmd(txGate.cmd),
  .gate_settled(txGate.settled), .rx_wanted(AdapterMainbandView.rx_wanted),
  .rx_active(rxGate.active), .rx_cleared(rxGate.cleared),
  .flits(retryTx.flitsSent), .unacked(8'(retryTx.unacked)),
  .scheduled(retryTx.scheduled), .replaying(retryTx.replaying),
  .write(records.write), .written(records.written),
  .seen({records.seen_REG, records.seen_REG_1, records.seen_REG_2,
         records.seen_REG_3, records.seen_REG_4, records.seen_REG_5,
         records.seen_REG_6, records.seen_REG_7, records.seen_REG_8,
         records.seen_REG_9, records.seen_REG_10, records.seen_REG_11,
         records.seen_REG_12, records.seen_REG_13, records.seen_REG_14,
         records.seen_REG_15, records.seen_REG_16, records.seen_REG_17}),
  .read(records.read), .record_valid(records.io_out_valid_REG),
  .committed(flitTx.committed),
  .kind({flitTx.kindHeld_nop, flitTx.kindHeld_replay,
         flitTx.kindHeld_payload}),
  .offer_owed(AdapterMainbandView.u_fv.offer_owed),
  .in_flit(AdapterMainbandView.u_fv.tx_in_flit),
  .format(AdapterMainbandView.format),
  .retry_on(AdapterMainbandView.retry_on),
  .used(AdapterMainbandView.u_fv.used),
  .in_use({inUse_flit68, inUse_endHeader, inUse_startHeader, inUse_latOpt,
           inUse_latOptOptional}),
  .in_retry(retryOn));

bind D2DMainbandModule parity_in_use_inv u_parity_inv (
  .rst(reset), .tx_rst(io_clkRst_txDivRst), .tx_gate(io_state_txGate),
  .rx_wanted(io_state_rxWanted), .rx_shut(io_state_rxShut),
  .gate_cmd(txGate.cmd), .gate_settled(txGate.io_settled),
  .agreed(AdapterMainbandView.u_parity.agreed), .in_use(parityInUse),
  .on_cmd(parityOnTx.cmd), .on_settled(parityOnTx.io_settled),
  .on_tx(parityOnTx.io_out), .tx_due(parityTx.isParity),
  .tx_sink(parityTx.io_sink), .rx_due(parityRx.isParity));
