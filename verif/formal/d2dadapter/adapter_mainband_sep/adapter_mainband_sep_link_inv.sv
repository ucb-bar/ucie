// Proof helpers for state that remains after a gate has shut

// Checker models the sink only by the time for which it may still act. Each
// synchronizer stage of the sink, there and back, lies within the window that
// is counted for it.
module sink_window_inv (
  input logic rst,
  input logic tx_rst,

  // {cmd, new, first, old, second, third}, and the same stages on the way back
  input logic [5:0] there,
  input logic [4:0] back,

  // Crossing of the transmit gate, and a flit in progress
  input logic [5:0] gate,
  input logic gate_settled,
  input logic committed,
  input logic there_leaves,
  input logic [2:0] there_left,
  input logic back_leaves,
  input logic [2:0] back_left,
  input logic again_leaves,
  input logic [2:0] again_left,
  input logic raw,
  input logic wanted,
  input logic wanted_q,
  input logic back_q
);

  function automatic logic covers(input logic leaves, input logic [2:0] left,
      input logic [3:0] late);
    return leaves || (!late[3] || left == 3'd4) && (!late[2] || left >= 3'd3) &&
      (!late[1] || left >= 3'd2) && (!late[0] || left >= 3'd1);
  endfunction
  function automatic logic [3:0] steps(input logic [4:0] way);
    return {way[4], way[2] || way[3], way[1], way[0]};
  endfunction
  wire cmd = there[5];

  default disable iff (rst);

  assert_adapter_mainband_inv_window_covers_way_to_tx: assert property (
      cmd |-> covers(there_leaves, there_left, steps(~there[4:0]))
  );

  assert_adapter_mainband_inv_window_covers_way_back: assert property (
      cmd |-> covers(back_leaves, back_left, steps(~back))
  );

  assert_adapter_mainband_inv_window_end_seen_only_if_wanted: assert property (
      cmd && back[0] |-> wanted_q || back_q
  );

  assert_adapter_mainband_inv_window_reopens_until_tx_follows: assert property (
      !cmd |-> covers(again_leaves, again_left, steps(there[4:0]))
  );

  // Gate opens no earlier than the sink shuts, though a first flop may be
  // one edge late. No flit therefore starts while the sink acts.
  assert_adapter_mainband_inv_gate_and_sink_mutually_exclusive: assert property (
    !(gate[5] && cmd));

  assert_adapter_mainband_inv_gate_opens_only_after_sink_ended: assert property (
    gate[5] |->
    !(gate[4] && there[4]) && !(gate[2] && there[2]) &&
    !(gate[1] && there[3]) && !(gate[0] && there[1]) &&
    !(committed && (!gate[0] || there[0])));

  // Sink is released only once the gate has reported the end of the flit
  assert_adapter_mainband_inv_sink_held_until_flit_end: assert property (
      (committed |-> (cmd ? wanted : there[4:0] == '0)) and
      (cmd && !wanted && !raw |-> gate_settled)
  );

endmodule

bind D2DMainbandModule sink_window_inv u_window_inv (
  .rst(reset), .tx_rst(io_clkRst_txDivRst),
  .there({txSink.cmd, txSink.u_inv.there_new, txSink.out_REG,
          txSink.u_inv.there_old, txSink.out_REG_1, txSink.out}),
  .back({txSink.u_inv.back_new, txSink.settled_REG, txSink.u_inv.back_old,
         txSink.settled_REG_1, txSink.settled_REG_2}),
  .gate({txGate.cmd, txGate.u_inv.there_new, txGate.out_REG,
         txGate.u_inv.there_old, txGate.out_REG_1, txGate.out}),
  .committed(flitTx.committed),
  .there_leaves(AdapterMainbandView.u_fv.u_sink.u_there.level_or_level_q),
  .there_left(AdapterMainbandView.u_fv.u_sink.u_there.edges_left),
  .back_leaves(AdapterMainbandView.u_fv.u_sink.u_back.level_or_level_q),
  .back_left(AdapterMainbandView.u_fv.u_sink.u_back.edges_left),
  .again_leaves(AdapterMainbandView.u_fv.u_sink.u_again.level_or_level_q),
  .again_left(AdapterMainbandView.u_fv.u_sink.u_again.edges_left),
  .gate_settled(txGate.settled), .raw(AdapterMainbandView.u_fv.raw),
  .wanted(AdapterMainbandView.tx_sink),
  .wanted_q(AdapterMainbandView.u_fv.u_sink.u_there.level_q),
  .back_q(AdapterMainbandView.u_fv.u_sink.u_again.level_q));

// Without Retry the engine and its record queue count nothing. For a new Link
// both are idle, with the gates shut.
module link_rest_inv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
(
  input logic rst,
  input logic tx_clk,
  input logic tx_rst,

  // Includes the clear of a new Link
  input logic tx_reset,
  input logic rx_rst,
  input logic fresh,
  input logic clear,
  input logic retry_used,
  input logic tx_closed,
  input logic tx_gate,
  input logic gate_cmd,
  input logic gate_settled,
  input logic rx_wanted,
  input logic rx_active,
  input logic rx_cleared,
  input logic [7:0] flits,
  input logic [7:0] unacked,
  input logic scheduled,
  input logic replaying,
  input logic [5:0] write,
  input logic [5:0] written,
  input logic [17:0] seen,
  input logic [5:0] read,
  input logic record_valid,
  input logic committed,
  input logic [2:0] kind,

  // FDI has to repeat the beat that RDI refused, or is within a flit
  input logic offer_owed,
  input logic in_flit,
  input format_t format,
  input logic retry_on,
  input format_t used,
  input logic [4:0] in_use,
  input logic in_retry
);

  wire counts = retry_used && !fresh;

  // Values that the first flops of the pointer may hold, from one or two edges
  // ago
  logic [5:0] written_new, written_old;
  always_ff @(posedge tx_clk or posedge tx_reset) begin
    if (tx_reset) {written_new, written_old} <= '0;
    else {written_new, written_old} <= {written, written_new};
  end

  default disable iff (rst);

  assert_adapter_mainband_inv_gate_settled_when_tx_closed: assert property (
    tx_closed |-> !gate_cmd && gate_settled);

  assert_adapter_mainband_inv_gates_shut_during_number_reset: assert property (
    fresh || clear |->
    !gate_cmd && gate_settled && !rx_active && rx_cleared &&
    !(clear && (tx_gate || rx_wanted)));

  assert_adapter_mainband_inv_record_queue_empty_without_retry: assert property (
    counts ||
    write == 0 && written == 0 && written_new == 0 && written_old == 0 &&
    seen == 0 && read == 0 && !record_valid);

  assert_adapter_mainband_inv_retry_engine_idle_without_retry: assert property (
    counts ||
    flits == 0 && unacked == 0 && !scheduled && !replaying);

  // Flit in progress is of one kind and in a built format, and a flit from
  // FDI is still offered
  assert_adapter_mainband_inv_one_kind_in_started_flit: assert property (
    committed |->
    $onehot(kind) && in_use[3:0] != 0);

  assert_adapter_mainband_inv_payload_flit_has_fdi_offer: assert property (
      committed && kind[0] |-> offer_owed || in_flit
  );

  assert_adapter_mainband_inv_only_built_format_selected: assert property (
      is_format_built(format, FORMATS) && is_format_built(used, FORMATS) &&
      $onehot0(in_use)
  );

  assert_adapter_mainband_inv_retry_only_with_flit_format: assert property (
      (!retry_on || format != '0) && (!retry_used || used != '0) &&
      (!in_retry || in_use != 0)
  );

endmodule
